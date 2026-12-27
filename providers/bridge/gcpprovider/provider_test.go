package gcpprovider

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

const (
	bucket = "shop-dev-bucket-images"
	topic  = "projects/shop-dev/topics/shop-dev-topic-order-created"
	sub    = "projects/shop-dev/subscriptions/shop-dev-subscription-send-mail"
	secret = "projects/shop-dev/secrets/shop-dev-secret-mail-token"
)

type backend http.HandlerFunc

func (b backend) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.Body != nil {
		defer r.Body.Close()
	}
	w := httptest.NewRecorder()
	b(w, r)
	return w.Result(), nil
}

func stub(t *testing.T, handler backend) contract.Provider {
	t.Helper()
	t.Setenv("GOOGLE_CLOUD_UNIVERSE_DOMAIN", "unexpected.invalid")
	t.Setenv("GOOGLE_API_USE_MTLS_ENDPOINT", "never")
	p, err := newProvider(t.Context(), handler)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func checkURL(t *testing.T, r *http.Request, method, host, path string) {
	t.Helper()
	if r.Method != method || r.URL.Scheme != "https" || r.URL.Host != host+".googleapis.com" || r.URL.EscapedPath() != path {
		t.Fatalf("unexpected %s %s", r.Method, r.URL)
	}
}

func checkJSON(t *testing.T, r *http.Request, want string) {
	t.Helper()
	var actual, expected any
	if err := json.NewDecoder(r.Body).Decode(&actual); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(want), &expected); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(actual, expected) {
		t.Fatalf("got %v, want %v", actual, expected)
	}
}

func TestInvalidADCIsRedacted(t *testing.T) {
	t.Setenv("GOOGLE_APPLICATION_CREDENTIALS", t.TempDir()+"/missing.json")
	t.Setenv("EXPERIMENTAL_GOOGLE_API_USE_S2A", "false")
	if p, err := New(t.Context()); p != nil || err != contract.ErrUnavailable {
		t.Fatal("expected sanitized credential failure")
	}
}

func TestObjectOperations(t *testing.T) {
	const key = "images/a b?%#"
	const objectPath = "/storage/v1/b/" + bucket + "/o/images%2Fa%20b%3F%25%23"
	data := []byte{0, 0xff, 0x7f, 0x80}
	input := contract.Request{Key: key, Data: base64.StdEncoding.EncodeToString(data)}
	var exists bool
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch r.Method {
		case "POST":
			checkURL(t, r, "POST", "storage", "/upload/storage/v1/b/"+bucket+"/o")
			if q.Get("uploadType") != "multipart" || q.Has("ifGenerationMatch") != input.IfAbsent {
				t.Fatal("invalid upload options", q)
			}
			if input.IfAbsent && q.Get("ifGenerationMatch") != "0" {
				t.Fatal("expected atomic create")
			}
			mediaType, params, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
			if err != nil || mediaType != "multipart/related" {
				t.Fatal("invalid content type")
			}
			parts := multipart.NewReader(r.Body, params["boundary"])
			meta, err := parts.NextPart()
			if err != nil {
				t.Fatal(err)
			}
			var attrs struct{ Name string }
			if err := json.NewDecoder(meta).Decode(&attrs); err != nil || attrs.Name != key {
				t.Fatal("invalid object name")
			}
			body, err := parts.NextPart()
			if err != nil || body.Header.Get("Content-Type") != "application/octet-stream" {
				t.Fatal("missing binary media")
			}
			if raw, err := io.ReadAll(body); err != nil || !bytes.Equal(data, raw) {
				t.Fatal("wrong upload bytes")
			}
			if exists && input.IfAbsent {
				w.WriteHeader(http.StatusPreconditionFailed)
				return
			}
			exists = true
			fmt.Fprint(w, `{}`)
		case "GET":
			checkURL(t, r, "GET", "storage", objectPath)
			if q.Get("alt") != "media" || r.Header.Get("Accept-Encoding") != "gzip" {
				t.Fatal("expected raw object download")
			}
			if !exists {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			w.Write(data)
		case "DELETE":
			checkURL(t, r, "DELETE", "storage", objectPath)
			exists = false
			w.WriteHeader(http.StatusNoContent)
		default:
			t.Fatal("unexpected method")
		}
	})
	for _, test := range []struct {
		action   string
		ifAbsent bool
		want     error
	}{
		{"put", true, nil},
		{"put", true, contract.ErrExists},
		{"put", false, nil},
		{"get", false, nil},
		{"delete", false, nil},
		{"get", false, contract.ErrNotFound},
	} {
		input.IfAbsent = test.ifAbsent
		out, err := p.Do(t.Context(), "bucket", bucket, test.action, input)
		if err != test.want || test.action == "get" && err == nil && out.Data != input.Data {
			t.Fatalf("%s: got %v, %v", test.action, out, err)
		}
	}
}

func TestListPages(t *testing.T) {
	const cursor = "opaque+/="
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		checkURL(t, r, "GET", "storage", "/storage/v1/b/"+bucket+"/o")
		q := r.URL.Query()
		if q.Get("prefix") != "img/" || q.Get("fields") != "items(name,size),nextPageToken" {
			t.Fatal(q)
		}
		switch {
		case q.Get("maxResults") == "100" && !q.Has("pageToken"):
			fmt.Fprint(w, `{"items":[{"name":"img/a","size":"4294967296"}],"nextPageToken":"opaque+/="}`)
		case q.Get("maxResults") == "1000" && q.Get("pageToken") == cursor:
			fmt.Fprint(w, `{}`)
		default:
			t.Fatal(q)
		}
	})
	req := contract.Request{Prefix: "img/"}
	page, err := p.Do(t.Context(), "bucket", bucket, "list", req)
	if err != nil || page.Cursor != cursor || !reflect.DeepEqual(page.Items, []contract.Object{{Key: "img/a", Size: 1 << 32}}) {
		t.Fatal(page, err)
	}
	req.Cursor, req.Limit = page.Cursor, 1000
	page, err = p.Do(t.Context(), "bucket", bucket, "list", req)
	if err != nil || page.Cursor != "" || len(page.Items) != 0 {
		t.Fatal(page, err)
	}
}

func TestPublishPullRetryAndAck(t *testing.T) {
	const data = "/wA="
	pulls := 0
	var calls []string
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "POST" || r.URL.Scheme != "https" || r.URL.Host != "pubsub.googleapis.com" {
			t.Fatal("unexpected Pub/Sub request")
		}
		_, action, _ := strings.Cut(r.URL.Path, ":")
		calls = append(calls, action)
		switch r.URL.Path {
		case "/v1/" + topic + ":publish":
			checkJSON(t, r, `{"messages":[{"data":"/wA="}]}`)
			fmt.Fprint(w, `{"messageIds":["12345"]}`)
		case "/v1/" + sub + ":pull":
			checkJSON(t, r, `{"maxMessages":1,"returnImmediately":true}`)
			if deadline, ok := r.Context().Deadline(); !ok || time.Until(deadline) > 2*time.Second {
				t.Fatal("pull is not time bounded")
			}
			pulls++
			if pulls == 3 {
				fmt.Fprint(w, `{}`)
				return
			}
			fmt.Fprintf(w, `{"receivedMessages":[{"ackId":"a/+%d=","message":{"messageId":"12345","data":"/wA="}}]}`, pulls)
		case "/v1/" + sub + ":modifyAckDeadline":
			checkJSON(t, r, `{"ackIds":["a/+1="],"ackDeadlineSeconds":0}`)
			fmt.Fprint(w, `{}`)
		case "/v1/" + sub + ":acknowledge":
			checkJSON(t, r, `{"ackIds":["a/+2="]}`)
			fmt.Fprint(w, `{}`)
		default:
			t.Fatal(r.URL.Path)
		}
	})
	msg, err := p.Do(t.Context(), "topic", topic, "publish", contract.Request{Data: data})
	if err != nil || msg.ID != "12345" {
		t.Fatal(msg, err)
	}
	for i, action := range []string{"retry", "ack"} {
		delivery, err := p.Do(t.Context(), "subscription", sub, "pull", contract.Request{})
		if err != nil || delivery.ID != msg.ID || delivery.Data != data || delivery.Token != fmt.Sprintf("a/+%d=", i+1) {
			t.Fatal(delivery, err)
		}
		if _, err := p.Do(t.Context(), "subscription", sub, action, contract.Request{Token: delivery.Token}); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := p.Do(t.Context(), "subscription", sub, "pull", contract.Request{}); err != contract.ErrNotFound {
		t.Fatal("expected empty pull")
	}
	if strings.Join(calls, ",") != "publish,pull,modifyAckDeadline,pull,acknowledge,pull" {
		t.Fatal(calls)
	}
}

func TestSecretLatestVersion(t *testing.T) {
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		checkURL(t, r, "GET", "secretmanager", "/v1/"+secret+"/versions/latest:access")
		fmt.Fprint(w, `{"payload":{"data":"MTIzNDU2Nzg5","dataCrc32c":"3808858755"}}`)
	})
	out, err := p.Do(t.Context(), "secret", secret, "get", contract.Request{})
	if err != nil || out.Data != "MTIzNDU2Nzg5" {
		t.Fatal("secret did not round trip")
	}
}

func TestInvalidRequestsDoNotCallGoogle(t *testing.T) {
	p := stub(t, func(http.ResponseWriter, *http.Request) { t.Fatal("unexpected API request") })
	for _, test := range []struct {
		kind, name, action string
		req                contract.Request
	}{
		{"bucket", "https://unexpected.invalid", "get", contract.Request{Key: "a"}},
		{"bucket", bucket, "delete", contract.Request{}},
		{"bucket", bucket, "list", contract.Request{Limit: -1}},
		{"bucket", bucket, "list", contract.Request{Limit: 1001}},
		{"bucket", bucket, "put", contract.Request{Key: "a", Data: "YQ"}},
		{"bucket", bucket, "put", contract.Request{Key: "a", Data: base64.StdEncoding.EncodeToString(make([]byte, maxObject+1))}},
		{"topic", topic, "publish", contract.Request{Data: "YQ==\n"}},
		{"topic", topic, "publish", contract.Request{Data: "YR=="}},
		{"topic", topic, "publish", contract.Request{Data: base64.StdEncoding.EncodeToString(make([]byte, maxMessage+1))}},
		{"subscription", topic, "pull", contract.Request{}},
		{"subscription", sub, "ack", contract.Request{}},
		{"secret", secret + "/versions/1", "get", contract.Request{}},
		{"secret", secret, "put", contract.Request{}},
	} {
		if _, err := p.Do(t.Context(), test.kind, test.name, test.action, test.req); err != contract.ErrInvalid {
			t.Fatalf("%s %s: got %v", test.kind, test.action, err)
		}
	}
}

func TestResponseBounds(t *testing.T) {
	for _, test := range []struct {
		kind, name, action, body string
		want                     error
	}{
		{"bucket", bucket, "get", strings.Repeat("a", maxObject), nil},
		{"bucket", bucket, "get", strings.Repeat("a", maxObject+1), contract.ErrInvalid},
		{"bucket", bucket, "list", `{"items":[{"name":"a","size":"9223372036854775808"}]}`, contract.ErrUnavailable},
		{"topic", topic, "publish", `{"messageIds":[]}`, contract.ErrUnavailable},
		{"subscription", sub, "pull", `{"receivedMessages":[null]}`, contract.ErrUnavailable},
		{"subscription", sub, "pull", `{"receivedMessages":[{"ackId":"a","message":{"messageId":"b","data":"` + base64.StdEncoding.EncodeToString(make([]byte, maxMessage+1)) + `"}}]}`, contract.ErrUnavailable},
		{"secret", secret, "get", `{"payload":{"data":"YQ==","dataCrc32c":"1"}}`, contract.ErrUnavailable},
		{"secret", secret, "get", `{"payload":{"data":"` + base64.StdEncoding.EncodeToString(make([]byte, maxSecret+1)) + `"}}`, contract.ErrUnavailable},
		{"secret", secret, "get", `{"payload":{"data":"YQ=="}}` + strings.Repeat(" ", maxObject), contract.ErrUnavailable},
	} {
		p := stub(t, func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, test.body) })
		out, err := p.Do(t.Context(), test.kind, test.name, test.action, contract.Request{Key: "a", Data: "YQ=="})
		if err != test.want || err != nil && !reflect.DeepEqual(out, contract.Response{}) {
			t.Fatalf("%s %s: got %v, want %v", test.kind, test.action, err, test.want)
		}
		if err == nil && out.Data != base64.StdEncoding.EncodeToString([]byte(test.body)) {
			t.Fatal("incorrect boundary-size object")
		}
	}
}

func TestMissingSubscriptionIsNotAnEmptyPoll(t *testing.T) {
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNotFound)
	})
	if _, err := p.Do(t.Context(), "subscription", sub, "pull", contract.Request{}); err != contract.ErrUnavailable {
		t.Fatalf("missing subscription: %v", err)
	}
}

func TestCloudFailuresAndRedirectsAreRedacted(t *testing.T) {
	for status, want := range map[int]error{
		307: contract.ErrUnavailable, 400: contract.ErrInvalid, 401: contract.ErrForbidden,
		403: contract.ErrForbidden, 404: contract.ErrNotFound, 429: contract.ErrUnavailable, 503: contract.ErrUnavailable,
	} {
		calls := 0
		p := stub(t, func(w http.ResponseWriter, r *http.Request) {
			calls++
			w.Header().Set("Location", "https://unexpected.invalid")
			w.WriteHeader(status)
			fmt.Fprint(w, `{"error":{"message":"sensitive provider diagnostic"}}`)
		})
		out, err := p.Do(t.Context(), "secret", secret, "get", contract.Request{})
		if calls != 1 || err != want || !reflect.DeepEqual(out, contract.Response{}) {
			t.Fatalf("HTTP %d: expected a single call and a sanitized failure", status)
		}
	}
}
