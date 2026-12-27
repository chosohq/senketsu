package proxy

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

type stub func(context.Context, string, string, string, contract.Request) (contract.Response, error)

func (fn stub) Do(ctx context.Context, kind, target, action string, req contract.Request) (contract.Response, error) {
	return fn(ctx, kind, target, action, req)
}

func call(h http.Handler, path, body string, edit func(*http.Request)) *httptest.ResponseRecorder {
	r := httptest.NewRequest("POST", path, strings.NewReader(body))
	r.Host = Address
	r.Header.Set("X-Senketsu-Provider", "1")
	if edit != nil {
		edit(r)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func TestBoundResourcesOnly(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bindings.json")
	if err := os.WriteFile(path, []byte(`{"bucket":{"receipts":"physical"},"cache":{"unrelated":[]},"secret":{"ReportsKey":"private"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	bindings, err := Load(path)
	if err != nil {
		t.Fatal(err)
	}
	requests := 0
	h := New(bindings, stub(func(ctx context.Context, kind, target, action string, input contract.Request) (contract.Response, error) {
		requests++
		if _, ok := ctx.Deadline(); !ok || kind != "bucket" || target != "physical" || action != "put" || !input.IfAbsent {
			t.Fatal("incorrect provider call")
		}
		return contract.Response{}, nil
	}))
	const endpoint = "/v1/bucket/receipts/put"
	const body = `{"key":"january/20","data":"YQ==","if_absent":true}`
	for _, tc := range []struct {
		path, body string
		edit       func(*http.Request)
	}{
		{"/v1/bucket/physical/put", body, nil},
		{"/v1/bucket/receipts/get?key=x", body, nil},
		{"/v1/bucket/receipts/publish", body, nil},
		{"/v1/secret/ReportsKey/get", "null", nil},
		{"/v1/bucket/receipts/list", "null", nil},
		{endpoint, `{"key":"../file"}`, nil},
		{endpoint, `{"key":"file","data":"%%%bad"}`, nil},
		{endpoint, body + "{}", nil},
		{endpoint, `{"key":"file","url":"not-bound"}`, nil},
		{endpoint, body, func(r *http.Request) { r.Host = "other" }},
		{endpoint, body, func(r *http.Request) { r.Header.Del("X-Senketsu-Provider") }},
		{endpoint, body, func(r *http.Request) { r.Header.Set("Origin", "https://example.org") }},
	} {
		if w := call(h, tc.path, tc.body, tc.edit); w.Code < 400 || requests != 0 {
			t.Fatalf("unexpected forwarding for %s: %d", tc.path, w.Code)
		}
	}
	w := call(h, endpoint, body, nil)
	if w.Code != 200 || requests != 1 || !strings.Contains(w.Body.String(), `"items":[]`) {
		t.Fatal(w.Code)
	}
}

func TestBoundedInputs(t *testing.T) {
	for _, n := range []int{256<<10 - 1, 256 << 10, 256<<10 + 1} {
		data := base64.StdEncoding.EncodeToString(make([]byte, n))
		if validInput("topic", "publish", &contract.Request{Data: data}) != (n <= 256<<10) {
			t.Fatalf("incorrect limit at %d", n)
		}
	}
	if validInput("subscription", "ack", &contract.Request{}) {
		t.Fatal("missing token")
	}
}

func TestProviderErrorsAreNeverForwarded(t *testing.T) {
	for err, want := range map[error]int{
		contract.ErrNotFound: 404, contract.ErrExists: 409, contract.ErrForbidden: 403,
		contract.ErrInvalid: 400, contract.ErrUnavailable: 503, context.DeadlineExceeded: 503,
	} {
		h := New(Bindings{"secret": {"ApiKey": "physical"}}, stub(func(context.Context, string, string, string, contract.Request) (contract.Response, error) {
			return contract.Response{Data: "private"}, fmt.Errorf("private: %w", err)
		}))
		w := call(h, "/v1/secret/ApiKey/get", `{}`, nil)
		if w.Code != want || w.Body.Len() != 0 || w.Header().Get("Cache-Control") != "no-store" {
			t.Fatal(w.Code)
		}
	}
}

func TestInvalidBindingsAndUnsupportedResources(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bindings.json")
	for _, fixture := range []string{`{}`, `{"x":{}}`, `{"bucket":{"wrong/label":"ok"}}`, `{"topic":{"events":""}}`, `{"secret":{"x":1}}`} {
		if err := os.WriteFile(path, []byte(fixture), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := Load(path); err == nil {
			t.Fatal("expected bad binding")
		}
	}
}

func TestBackpressure(t *testing.T) {
	h := New(Bindings{"bucket": {"invoices": "receipts"}}, stub(func(context.Context, string, string, string, contract.Request) (contract.Response, error) {
		return contract.Response{Items: []contract.Object{{Key: "order", Size: 42}}}, nil
	}))
	for len(h.slots) < cap(h.slots) {
		h.slots <- struct{}{}
	}
	if call(h, "/v1/bucket/invoices/list", `{}`, nil).Code != 503 {
		t.Fatal("overloaded handler should shed requests")
	}
	<-h.slots
	w := call(h, "/v1/bucket/invoices/list", `{}`, nil)
	var got contract.Response
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || len(got.Items) != 1 || got.Items[0].Size != 42 {
		t.Fatal("expected list response")
	}
}

func TestSigningRequiresSeparateReadAndWriteOptIn(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bindings.json")
	const base = `{"bucket":{"files":"physical"},"sign-download":{"files":"`
	if err := os.WriteFile(path, []byte(base+`other"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(path); err == nil {
		t.Fatal("inconsistent bucket accepted")
	}
	if err := os.WriteFile(path, []byte(base+`physical"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	b, err := Load(path)
	if err != nil {
		t.Fatal(err)
	}
	calls := 0
	h := New(b, stub(func(_ context.Context, kind, target, action string, req contract.Request) (contract.Response, error) {
		calls++
		if kind != "bucket" || target != "physical" || action != "sign-download" || req.TTL != 3600 || req.Key != "x" {
			t.Fatal("unexpected signing inputs")
		}
		return contract.Response{}, nil
	}))
	const body = `{"key":"x","ttl_seconds":3600}`
	const download = "/v1/bucket/files/sign-download"
	if call(h, "/v1/bucket/files/sign-upload", body, nil).Code != 403 || call(h, download, `{"key":"x"}`, nil).Code != 400 ||
		call(h, download, `{"key":"x","ttl_seconds":604801}`, nil).Code != 400 || call(h, download, body, nil).Code != 200 || calls != 1 {
		t.Fatal("signing policy mismatch")
	}
}
