package proxy

import (
	"context"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestAttributePatchPermissionsAndGrammar(t *testing.T) {
	const root = "/v1/bucket/files/"
	const action = "replace-metadata-if-match"
	const edit = `{"key":"k","if_match":"s3:abc","patch":{"cache_control":"private","content_disposition":""}}`
	b := Bindings{"bucket": {"files": "physical"}}
	b[action] = b["bucket"]
	b["put-if-match"] = b["bucket"]
	calls := 0
	p := stub(func(_ context.Context, kind, target, op string, req contract.Request) (contract.Response, error) {
		calls++
		if op != action || req.Patch == nil || req.Headers != nil || req.IfMatch != "s3:abc" {
			t.Fatal("wrong attribute request")
		}
		if calls == 1 {
			if len(req.Patch.Metadata) != 2 || req.Patch.Metadata["0"] != "v" || req.Patch.Metadata["a-b_c9"] != "x y" {
				t.Fatal("lost metadata")
			}
		} else if req.Patch.Metadata != nil || req.Patch.ContentDisposition == nil || *req.Patch.ContentDisposition != "" {
			t.Fatal("omitted metadata or explicit clear was changed")
		}
		return contract.Response{Written: &contract.Revision{Revision: "s3:abc"}}, nil
	})
	limited, err := b.Restrict(document(t, `{"api":{"bucket":{"files":["replace-metadata-if-match"]}}}`), "api")
	if err != nil {
		t.Fatal(err)
	}
	if call(limited.Handler(p), root+action, edit, nil).Code != 403 || calls != 0 {
		t.Fatal("metadata-only permission could edit serving headers")
	}
	const tags = `{"key":"k","if_match":"s3:abc","patch":{"metadata":{"0":"v","a-b_c9":"x y"}}}`
	if call(limited.Handler(p), root+action, tags, nil).Code != 200 || calls != 1 {
		t.Fatal("portable keys refused")
	}
	h := New(b, p)
	for _, bad := range []string{
		`{"metadata":{"0":"v","\u0030":"w"}}`, `{"metadata":{"_":"bad"}}`, `{"metadata":{"a":"é"}}`,
		`{"metadata":{"a":"x\n"}}`, `{"metadata":null}`, `{"metadata":{"0":" x"}}`,
		`{"content_type":"text\r\nx"}`, `{"content_disposition":"bad\t"}`, `{"cache_control":"` + strings.Repeat("a", 513) + `"}`,
		`{"metadata":{}},"headers":{"metadata":{}}`, `{"metadata":{}},"version":"v2"`,
	} {
		if call(h, root+action, `{"key":"k","if_match":"s3:abc","patch":`+bad+`}`, nil).Code != 400 {
			t.Errorf("accepted %s", bad)
		}
	}
	if call(h, root+"put-if-match", edit, nil).Code != 400 || calls != 1 {
		t.Fatal("misplaced or invalid attribute edits reached provider")
	}
	if call(h, root+action, edit, nil).Code != 200 || calls != 2 {
		t.Fatal("valid request failed after refusal")
	}
}
