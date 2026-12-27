package proxy

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestObjectWireCompatibility(t *testing.T) {
	const root = "/v1/bucket/files/"
	b := Bindings{"bucket": {"files": "physical"}}
	for _, action := range []string{"attrs", "put-if-match", "list-versions"} {
		b[action] = b["bucket"]
	}
	h := New(b, stub(func(_ context.Context, kind, target, action string, req contract.Request) (contract.Response, error) {
		switch action {
		case "put":
			if !req.IfAbsent || req.Data != "YWJjZGVm" {
				t.Fatal("legacy create was altered")
			}
			return contract.Response{}, nil
		case "attrs":
			return contract.Response{Attrs: &contract.ObjectAttrs{
				Key: req.Key, Size: 6, Modified: 42, Revision: contract.Revision{Revision: "s3:abc", Version: "v1"},
				ObjectHeaders: contract.ObjectHeaders{ContentType: "text/plain", CacheControl: "private", Metadata: map[string]string{"owner": "team"}},
			}}, nil
		case "put-if-match":
			if req.IfMatch != "gcs:87" || req.Headers.ContentType != "application/octet-stream" || req.Data != "eA==" {
				t.Fatal("wrong conditional write")
			}
			return contract.Response{Written: &contract.Revision{Revision: "gcs:88", Version: "88"}}, nil
		case "list-versions":
			return contract.Response{History: &contract.VersionPage{Items: []contract.Version{}}}, nil
		default:
			t.Fatal("unexpected action")
			return contract.Response{}, nil
		}
	}))
	legacy, err := json.Marshal(contract.Request{Key: "a/b", Data: "YWJjZGVm", IfAbsent: true})
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct{ action, body, want string }{
		{"put", string(legacy), `{"data":"","id":"","token":"","cursor":"","items":[]}`},
		{"attrs", `{"key":"a/b"}`, `{"data":"","id":"","token":"","cursor":"","items":[],"attrs":{"key":"a/b","size":6,"modified":42,"revision":"s3:abc","version":"v1","content_type":"text/plain","cache_control":"private","metadata":{"owner":"team"}}}`},
		{"put-if-match", `{"key":"k","data":"eA==","if_absent":false,"if_match":"gcs:87","headers":{"content_type":"application/octet-stream","cache_control":"","metadata":{}}}`, `{"data":"","id":"","token":"","cursor":"","items":[],"written":{"revision":"gcs:88","version":"88"}}`},
		{"list-versions", `{"limit":100}`, `{"data":"","id":"","token":"","cursor":"","items":[],"history":{"items":[],"cursor":""}}`},
	} {
		w := call(h, root+tc.action, tc.body, nil)
		if w.Code != 200 || strings.TrimSpace(w.Body.String()) != tc.want {
			t.Fatal("unexpected wire response for", tc.action, w.Code)
		}
	}
}

func TestObjectOperationsRequireBothOptIns(t *testing.T) {
	const root = "/v1/bucket/files/"
	const base = `{"bucket":{"files":"physical"}`
	for action, body := range map[string]string{
		"attrs":                     `{"key":"k"}`,
		"attrs-version":             `{"key":"k","version":"v1"}`,
		"get-range":                 `{"key":"k","range":{"offset":1,"length":3,"suffix":false}}`,
		"get-version":               `{"key":"k","version":"v1"}`,
		"delete-version":            `{"key":"k","version":"v1"}`,
		"list-versions":             `{"limit":10}`,
		"put-with-attrs":            `{"key":"k","data":"","headers":{"content_type":"text/plain","metadata":{}}}`,
		"create-with-attrs":         `{"key":"k","data":"","if_absent":true,"headers":{"content_type":"text/plain","metadata":{}}}`,
		"put-if-match":              `{"key":"k","data":"YQ==","if_match":"gcs:1","headers":{"content_type":"text/plain","metadata":{}}}`,
		"delete-if-match":           `{"key":"k","if_match":"s3:abc"}`,
		"replace-metadata-if-match": `{"key":"k","if_match":"s3:abc","headers":{"metadata":{}}}`,
	} {
		t.Run(action, func(t *testing.T) {
			binding := func(target string) string {
				return document(t, fmt.Sprintf(base+`,%q:{"files":%q}}`, action, target))
			}
			grant := document(t, fmt.Sprintf(`{"api":{"bucket":{"files":[%q]}}}`, action))
			if _, err := Load(binding("other")); err == nil {
				t.Fatal("allowed mismatched physical bucket")
			}
			legacy, err := Load(document(t, base+`}`))
			if err != nil {
				t.Fatal(err)
			}
			if _, err = legacy.Restrict(grant, "api"); err == nil {
				t.Fatal("grant without matching bucket scope")
			}
			b, err := Load(binding("physical"))
			if err != nil {
				t.Fatal(err)
			}
			limited, err := b.Restrict(document(t, `{"api":{"bucket":{"files":["get","list","create","delete"]}}}`), "api")
			if err != nil {
				t.Fatal(err)
			}
			explicit, err := b.Restrict(grant, "api")
			if err != nil {
				t.Fatal(err)
			}
			calls := 0
			p := stub(func(_ context.Context, kind, target, op string, req contract.Request) (contract.Response, error) {
				calls++
				if kind != "bucket" || target != "physical" || op != action {
					t.Fatal("unexpected dispatch")
				}
				return contract.Response{Data: "private"}, fmt.Errorf("private: %w", contract.ErrPrecondition)
			})
			if call(New(legacy, p), root+action, body, nil).Code != 403 || call(limited.Handler(p), root+action, body, nil).Code != 403 ||
				call(explicit.Handler(p), root+"get", `{"key":"k"}`, nil).Code != 403 || calls != 0 {
				t.Fatal("legacy or unrelated permission enabled an operation")
			}
			for _, h := range []*Handler{New(b, p), explicit.Handler(p)} {
				w := call(h, root+action, body, nil)
				if w.Code != 412 || w.Body.Len() != 0 || w.Header().Get("Cache-Control") != "no-store" {
					t.Fatal("expected a redacted conditional failure", w.Code)
				}
			}
			if calls != 2 {
				t.Fatal("wrong call count")
			}
		})
	}
}

func TestInvalidOptionsNeverReachProvider(t *testing.T) {
	b := Bindings{"bucket": {"files": "physical"}}
	for scope := range bucketScopes {
		b[scope] = b["bucket"]
	}
	h := New(b, stub(func(context.Context, string, string, string, contract.Request) (contract.Response, error) {
		t.Fatal("invalid input reached provider")
		return contract.Response{}, nil
	}))
	for _, tc := range []struct{ action, body string }{
		{"get", `{"key":"x","version":"v1"}`},
		{"get", `{"key":"x","range":{"length":1}}`},
		{"delete", `{"key":"x","if_match":"s3:abc"}`},
		{"delete", `{"key":"x","version":"v1"}`},
		{"delete", `{"key":"x","version":""}`},
		{"put", `{"key":"x","data":"","if_match":""}`},
		{"put", `{"key":"x","data":"","if_absent":true,"if_match":"s3:abc"}`},
		{"put", `{"key":"x","if_absent":true,"IF_ABSENT":false}`},
		{"put", `{"key":"x","if_absent":true,"if_absent":false}`},
		{"put", `{"key":"x","if_absent":null}`},
		{"put", `{"key":"x","headers":{"metadata":{}}}`},
		{"list", `{"version":"v1"}`},
		{"attrs", `{"key":"x","version":"v1"}`},
		{"attrs-version", `{"key":"x"}`},
		{"delete-version", `{"key":"x","version":""}`},
		{"delete-version", `{"key":"x","version":"v1","if_match":"s3:abc"}`},
		{"get-version", `{"key":"x","version":"v\n"}`},
		{"get-range", `{"key":"x"}`},
		{"get-range", `{"key":"x","range":{"length":0}}`},
		{"get-range", `{"key":"x","range":{"length":1,"offset":9223372036854775807}}`},
		{"get-range", `{"key":"x","range":{"length":1,"offset":2,"suffix":true}}`},
		{"get-range", `{"key":"x","range":{"length":1},"version":"v1"}`},
		{"list-versions", `{"limit":1001}`},
		{"list-versions", `{"limit":1,"prefix":"../"}`},
		{"put-if-match", `{"key":"x","data":"","headers":{"content_type":"text/plain","metadata":{}}}`},
		{"put-if-match", `{"key":"x","if_match":"s3:abc","headers":{"content_type":"text/plain","metadata":{}}}`},
		{"create-with-attrs", `{"key":"x","data":"","headers":{"content_type":"text/plain","metadata":{}}}`},
		{"create-with-attrs", `{"key":"x","data":"YR==","if_absent":true,"headers":{"content_type":"text/plain","metadata":{}}}`},
		{"put-with-attrs", `{"key":"x","data":"","headers":{"content_type":"x\r\nbad","metadata":{}}}`},
		{"delete-if-match", `{"key":"x","if_match":"s3:*"}`},
		{"delete-if-match", `{"key":"x","if_match":"s3:a,b"}`},
		{"delete-if-match", `{"key":"x","if_match":"gcs:0"}`},
		{"delete-if-match", `{"key":"x","if_match":"gcs:01"}`},
		{"replace-metadata-if-match", `{"key":"x","if_match":"s3:abc","headers":{}}`},
		{"replace-metadata-if-match", `{"key":"x","if_match":"s3:abc","headers":{"metadata":{"k":"a","k":"b"}}}`},
		{"replace-metadata-if-match", `{"key":"x","if_match":"s3:abc","headers":{"metadata":{"k":"a\nb"}}}`},
		{"replace-metadata-if-match", `{"key":"x","if_match":"s3:abc","headers":{"metadata":{"k":"` + strings.Repeat("a", 513) + `"}}}`},
	} {
		if w := call(h, "/v1/bucket/files/"+tc.action, tc.body, nil); w.Code != 400 || w.Body.Len() != 0 {
			t.Fatal("expected invalid input for", tc.action, w.Code)
		}
	}
}
