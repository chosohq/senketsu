package proxy

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func document(t *testing.T, body string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "map.json")
	if err := os.WriteFile(path, []byte(body), 0600); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestScopeChecksBeforeProvider(t *testing.T) {
	b := Bindings{
		"bucket":        {"covers": "book-covers", "other": "private"},
		"sign-download": {"covers": "book-covers"},
		"sign-upload":   {"covers": "book-covers"},
		"topic":         {"covers": "unrelated"},
	}
	scope, err := b.Restrict(document(t, `{
		"api":{"secret":{"UnboundInWorker":["get"]}},
		"worker":{"bucket":{"covers":["get","create","sign-download"]}}
	}`), "worker")
	if err != nil {
		t.Fatal(err)
	}
	calls := 0
	h := scope.Handler(stub(func(_ context.Context, kind, name, action string, req contract.Request) (contract.Response, error) {
		calls++
		if kind != "bucket" || name != "book-covers" || (action == "put" && !req.IfAbsent) {
			t.Fatal("unexpected provider dispatch")
		}
		return contract.Response{}, nil
	}))
	const key = `{"key":"book.png"}`
	const sign = `{"key":"book.png","ttl_seconds":60}`
	const create = `{"key":"book.png","if_absent":true}`
	for _, tc := range []struct{ path, body string }{
		{"bucket/other/get", key},
		{"bucket/book-covers/get", key},
		{"bucket/covers/put", key},
		{"bucket/covers/put", `{"key":"book.png","if_absent":false}`},
		{"bucket/covers/create", create},
		{"bucket/covers/delete", key},
		{"bucket/covers/list", `{}`},
		{"bucket/covers/sign-upload", sign},
		{"topic/covers/publish", `{"data":"YQ=="}`},
	} {
		w := call(h, "/v1/"+tc.path, tc.body, nil)
		if w.Code != 403 || w.Body.Len() != 0 || calls != 0 {
			t.Fatalf("denied %s: status %d, calls %d", tc.path, w.Code, calls)
		}
	}
	for action, body := range map[string]string{"get": key, "put": create, "sign-download": sign} {
		w := call(h, "/v1/bucket/covers/"+action, body, nil)
		if w.Code != 200 {
			t.Fatalf("granted %s: status %d", action, w.Code)
		}
	}
	if calls != 3 {
		t.Fatal("wrong number of provider calls")
	}
}

func TestInvalidGrants(t *testing.T) {
	const valid = `{"api":{"bucket":{"books":["get"]}}}`
	b := Bindings{"bucket": {"books": "public"}}
	for _, body := range []string{
		`{}`, `null`, `[]`, `{"api":null}`, `{"api":{}}`, `{"api":{"bucket":{}}}`,
		`{"api":{"bucket":{"books":[]}}}`, `{"api":{"bucket":{"books":null}}}`,
		`{"api":{"bucket":{"books":["get","get"]}}}`, `{"api":{"bucket":{"books":["put","create"]}}}`,
		`{"api":{"bucket":{"books":["sign-upload"]}}}`, `{"api":{"bucket":{"unbound":["get"]}}}`,
		`{"api":{"bucket":{"books":["*"]}}}`, `{"api":{"bucket":{"books":["pull"]}}}`,
		`{"api":{"database":{"books":["get"]}}}`, `{"api":{"bucket":{"books":"get"}}}`,
		`{"api":{"bucket":{"books":["get"]}},"worker":{"bucket":{"Bad":["get"]}}}`,
		`{"api":{"bucket":{"books":["get"]}},"admin":{"bucket":{"books":["get"]}}}`,
		`{"worker":{"bucket":{"books":["get"]}}}`,
		`{"api":{},"\u0061pi":{"bucket":{"books":["get"]}}}`,
		`{"api":{"bucket":{},"bucket":{"books":["get"]}}}`,
		`{"api":{"bucket":{"books":["delete"],"books":["get"]}}}`,
		valid + `{}`, valid + strings.Repeat(" ", 1<<20),
	} {
		if _, err := b.Restrict(document(t, body), "api"); err == nil {
			t.Fatalf("unexpectedly accepted %.128s", body)
		}
	}
	b["bucket"]["alias"] = "public"
	if _, err := b.Restrict(document(t, valid), "api"); err == nil {
		t.Fatal("ambiguous physical alias")
	}
}

func TestStrictBindingMaps(t *testing.T) {
	for _, body := range []string{
		`{"bucket":{"books":"a"},"bucket":{"books":"b"}}`,
		`{"bucket":{"books":"a","b\u006foks":"b"}}`,
		`{"bucket":{"books":"a"},"cache":{"a":1,"a":2}}`,
		"{\"bucket\":{\"books\":\"\xff\"}}",
	} {
		if _, err := Load(document(t, body)); err == nil {
			t.Fatal("invalid binding accepted")
		}
	}
}

func TestSubscriptionIdentity(t *testing.T) {
	for _, body := range []string{
		`{"subscription":{"orders.created.notify":"one","notify":"two"}}`,
		`{"subscription":{"orders.created.notify":"one","orders.paid.notify":"one"}}`,
		`{"subscription":{"orders..notify":"one"}}`,
		`{"subscription":{"orders.created.":"one"}}`,
		`{"subscription":{"orders.created.Bad":"one"}}`,
	} {
		if _, err := Load(document(t, body)); err == nil {
			t.Fatal("invalid or ambiguous subscription accepted")
		}
	}
	b, err := Load(document(t, `{"subscription":{"orders.created.notify":"created-queue","orders.paid.notify":"paid-queue"}}`))
	if err != nil {
		t.Fatal(err)
	}
	grants := document(t, `{"api":{"subscription":{"orders.paid.notify":["pull"]}},"worker":{"subscription":{"orders.created.notify":["pull","ack","retry"]}}}`)
	for _, tc := range []struct{ role, allowed, denied, queue string }{
		{"api", "orders.paid.notify", "orders.created.notify", "paid-queue"},
		{"worker", "orders.created.notify", "orders.paid.notify", "created-queue"},
	} {
		scope, err := b.Restrict(grants, tc.role)
		if err != nil {
			t.Fatal(err)
		}
		count := 0
		h := scope.Handler(stub(func(_ context.Context, kind, target, action string, req contract.Request) (contract.Response, error) {
			if kind != "subscription" || target != tc.queue {
				t.Fatalf("wrong target for %s: %s", tc.role, target)
			}
			count++
			return contract.Response{}, nil
		}))
		for _, name := range []string{"notify", tc.denied, tc.allowed} {
			for action, body := range map[string]string{"pull": `{}`, "ack": `{"token":"a"}`, "retry": `{"token":"b"}`} {
				w := call(h, "/v1/subscription/"+name+"/"+action, body, nil)
				allowed := name == tc.allowed && (action == "pull" || tc.role == "worker")
				if (allowed && w.Code != 200) || (!allowed && w.Code != 403) {
					t.Fatalf("%s %s %s: %d", tc.role, name, action, w.Code)
				}
			}
		}
		if (tc.role == "worker" && count != 3) || (tc.role == "api" && count != 1) {
			t.Fatal("unexpected provider calls")
		}
	}
}

func TestEnvironmentRequiresBothSettings(t *testing.T) {
	t.Setenv("SENKETSU_BINDINGS", document(t, `{"bucket":{"books":"public"}}`))
	const role, grants = "SENKETSU_PROVIDER_ROLE", "SENKETSU_GRANTS"
	path := document(t, `{"api":{"bucket":{"books":["get"]}}}`)
	for _, name := range []string{role, grants} {
		t.Setenv(name, "")
		if err := os.Unsetenv(name); err != nil {
			t.Fatal(err)
		}
	}
	legacy, err := FromEnvironment()
	if err != nil {
		t.Fatal(err)
	}
	op := operation{"bucket", "books", "delete"}
	if _, mode := legacy.resolve(op); mode != allowed {
		t.Fatal("unexpected change to legacy bindings")
	}
	reject := func() {
		t.Helper()
		if scope, err := FromEnvironment(); err == nil || strings.Contains(err.Error(), "private") || scope.bindings != nil {
			t.Fatal("expected a sanitized startup failure without fallback")
		}
	}
	t.Setenv(role, "api")
	reject()
	if err := os.Unsetenv(role); err != nil {
		t.Fatal(err)
	}
	t.Setenv(grants, path)
	reject()
	for _, id := range []string{"", "worker", "private", "API"} {
		t.Setenv(role, id)
		reject()
	}
	t.Setenv(role, "api")
	for _, file := range []string{"", path + "-private", document(t, `{"private":true}`)} {
		t.Setenv(grants, file)
		reject()
	}
	t.Setenv(grants, path)
	scoped, err := FromEnvironment()
	if err != nil {
		t.Fatal(err)
	}
	if _, mode := scoped.resolve(op); mode != denied {
		t.Fatal("environment did not restrict bridge")
	}
}
