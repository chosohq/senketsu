package awsprovider

import (
	"encoding/base64"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestRejectedBeforeDispatch(t *testing.T) {
	p := testProvider(t, func(http.ResponseWriter, *http.Request) {
		t.Fatal("unexpected AWS request")
	})
	for _, tc := range []struct {
		kind, name, action string
		req                contract.Request
	}{
		{"bucket", "https://untrusted.invalid", "list", contract.Request{}},
		{"bucket", bucket, "get", contract.Request{}},
		{"bucket", bucket, "put", contract.Request{Key: "k", Data: "AQ"}},
		{"bucket", bucket, "put", contract.Request{Key: "k", Data: "AB=="}},
		{"bucket", bucket, "put", contract.Request{Key: "k", Data: base64.StdEncoding.EncodeToString(make([]byte, maxObjectBytes+1))}},
		{"bucket", bucket, "list", contract.Request{Limit: -1}},
		{"bucket", bucket, "list", contract.Request{Limit: 1001}},
		{"topic", topic, "publish", contract.Request{Data: "AA==\n"}},
		{"topic", topic, "publish", contract.Request{Data: base64.StdEncoding.EncodeToString(make([]byte, maxMessageBytes+1))}},
		{"subscription", "https://untrusted.invalid", "pull", contract.Request{}},
		{"subscription", queue, "ack", contract.Request{}},
		{"subscription", queue, "retry", contract.Request{Token: strings.Repeat("a", 1025)}},
		{"secret", secret, "put", contract.Request{}},
		{"unknown", secret, "get", contract.Request{}},
	} {
		if _, err := p.Do(t.Context(), tc.kind, tc.name, tc.action, tc.req); err != contract.ErrInvalid {
			t.Fatalf("%s/%s: %v", tc.kind, tc.action, err)
		}
	}
}

func TestSanitizedServiceErrors(t *testing.T) {
	for _, tc := range []struct {
		label, kind, name, action string
		status                    int
		body                      string
		want                      error
	}{
		{"missing key", "bucket", bucket, "get", 404, `<Error><Code>NoSuchKey</Code></Error>`, contract.ErrNotFound},
		{"if absent", "bucket", bucket, "put", 412, `<Error><Code>PreconditionFailed</Code></Error>`, contract.ErrExists},
		{"write conflict", "bucket", bucket, "put", 409, `<Error><Code>ConditionalRequestConflict</Code></Error>`, contract.ErrUnavailable},
		{"denied", "secret", secret, "get", 400, `{"__type":"AccessDeniedException","Message":"private diagnostics"}`, contract.ErrForbidden},
		{"missing secret", "secret", secret, "get", 400, `{"__type":"ResourceNotFoundException"}`, contract.ErrNotFound},
		{"stale receipt", "subscription", queue, "ack", 400, `{"__type":"ReceiptHandleIsInvalid"}`, contract.ErrInvalid},
		{"missing queue", "subscription", queue, "pull", 400, `{"__type":"QueueDoesNotExist"}`, contract.ErrUnavailable},
		{"throttled", "topic", topic, "publish", 429, `<ErrorResponse><Error><Code>Throttled</Code><Message>private diagnostics</Message></Error></ErrorResponse>`, contract.ErrUnavailable},
		{"invalid message", "subscription", queue, "pull", 200, `{"Messages":[{"MessageId":"id","ReceiptHandle":"token","Body":"not base64"}]}`, contract.ErrUnavailable},
		{"oversized secret", "secret", secret, "get", 200, `{"SecretString":"` + strings.Repeat("x", 65537) + `"}`, contract.ErrUnavailable},
		{"bad page", "bucket", bucket, "list", 200, `<ListBucketResult><IsTruncated>true</IsTruncated></ListBucketResult>`, contract.ErrUnavailable},
	} {
		t.Run(tc.label, func(t *testing.T) {
			p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
				w.WriteHeader(tc.status)
				fmt.Fprint(w, tc.body)
			})
			req := contract.Request{Key: "k", Data: "AA==", IfAbsent: true, Token: "receipt"}
			out, err := p.Do(t.Context(), tc.kind, tc.name, tc.action, req)
			if err != tc.want || out.Data != "" || out.Token != "" || out.ID != "" {
				t.Fatalf("expected only %v, got %v", tc.want, err)
			}
		})
	}
}

func TestObjectReadLimitWithoutContentLength(t *testing.T) {
	size := maxObjectBytes
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		w.Write(make([]byte, size))
	})
	req := contract.Request{Key: "k"}
	out, err := p.Do(t.Context(), "bucket", bucket, "get", req)
	if err != nil || len(out.Data) != base64.StdEncoding.EncodedLen(maxObjectBytes) {
		t.Fatal("object at limit", err)
	}
	size++
	out, err = p.Do(t.Context(), "bucket", bucket, "get", req)
	if err != contract.ErrInvalid || out.Data != "" {
		t.Fatal("object over limit", err)
	}
}

func TestNoRedirects(t *testing.T) {
	calls := 0
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		calls++
		http.Redirect(w, r, "https://untrusted.invalid", http.StatusTemporaryRedirect)
	})
	_, err := p.Do(t.Context(), "bucket", bucket, "get", contract.Request{Key: "k"})
	if err != contract.ErrUnavailable || calls != 1 {
		t.Fatalf("redirect: %v after %d requests", err, calls)
	}
}
