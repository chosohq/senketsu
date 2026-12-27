package awsprovider

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

const (
	bucket = "shop-dev-bucket-order-files"
	topic  = "arn:aws:sns:us-west-2:111122223333:shop-dev-topic-order-created"
	queue  = "https://sqs.us-west-2.amazonaws.com/111122223333/shop-dev-subscription-send-mail"
	secret = "arn:aws:secretsmanager:us-west-2:111122223333:secret:shop-dev-secret-mail-token-abcdef"
)

type stub func(http.ResponseWriter, *http.Request)

func (s stub) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.Body != nil {
		defer req.Body.Close()
	}
	rec := httptest.NewRecorder()
	s(rec, req)
	return rec.Result(), nil
}

func testEnv(t *testing.T) {
	t.Helper()
	t.Setenv("AWS_CONFIG_FILE", os.DevNull)
	t.Setenv("AWS_SHARED_CREDENTIALS_FILE", os.DevNull)
	t.Setenv("AWS_PROFILE", "")
	t.Setenv("AWS_DEFAULT_PROFILE", "")
	t.Setenv("AWS_EC2_METADATA_DISABLED", "true")
	t.Setenv("AWS_ACCESS_KEY", "")
	t.Setenv("AWS_SECRET_KEY", "")
	t.Setenv("AWS_ACCESS_KEY_ID", "test-only")
	t.Setenv("AWS_SECRET_ACCESS_KEY", "test-only")
	t.Setenv("AWS_SESSION_TOKEN", "test-only")
	t.Setenv("AWS_REGION", "us-west-2")
	t.Setenv("AWS_DEFAULT_REGION", "")
	t.Setenv("AWS_USE_FIPS_ENDPOINT", "false")
	t.Setenv("AWS_USE_DUALSTACK_ENDPOINT", "false")
	t.Setenv("AWS_IGNORE_CONFIGURED_ENDPOINT_URLS", "false")
	t.Setenv("AWS_ENDPOINT_URL", "https://untrusted.invalid")
	for _, service := range []string{"S3", "SNS", "SQS", "SECRETS_MANAGER"} {
		t.Setenv("AWS_ENDPOINT_URL_"+service, "https://untrusted.invalid")
	}
}

func testProvider(t *testing.T, handle stub) contract.Provider {
	t.Helper()
	testEnv(t)
	p, err := load(t.Context(), stub(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Scheme != "https" || !strings.HasPrefix(r.Header.Get("Authorization"), "AWS4-HMAC-SHA256 ") ||
			r.Header.Get("X-Amz-Security-Token") != "test-only" {
			t.Fatal("expected an HTTPS request signed by the SDK with the test session")
		}
		handle(w, r)
	}))
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func TestRequiresRegion(t *testing.T) {
	testEnv(t)
	t.Setenv("AWS_REGION", "")
	if _, err := New(t.Context()); err != contract.ErrUnavailable {
		t.Fatalf("missing region: %v", err)
	}
}

func TestWebIdentity(t *testing.T) {
	testEnv(t)
	t.Setenv("AWS_ENDPOINT_URL", "")
	t.Setenv("AWS_ENDPOINT_URL_STS", "")
	t.Setenv("AWS_ACCESS_KEY_ID", "")
	t.Setenv("AWS_SECRET_ACCESS_KEY", "")
	t.Setenv("AWS_SESSION_TOKEN", "")
	const role = "arn:aws:iam::111122223333:role/test-only"
	t.Setenv("AWS_ROLE_ARN", role)
	token := filepath.Join(t.TempDir(), "projected-token")
	if err := os.WriteFile(token, []byte("synthetic-test-token"), 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("AWS_WEB_IDENTITY_TOKEN_FILE", token)
	p, err := load(t.Context(), stub(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Host {
		case "sts.us-west-2.amazonaws.com":
			if err := r.ParseForm(); err != nil || r.PostForm.Get("Action") != "AssumeRoleWithWebIdentity" ||
				r.PostForm.Get("RoleArn") != role || r.PostForm.Get("WebIdentityToken") != "synthetic-test-token" {
				t.Error("expected the SDK to exchange the projected token for role credentials")
			}
			fmt.Fprint(w, `<AssumeRoleWithWebIdentityResponse><AssumeRoleWithWebIdentityResult><Credentials>
				<AccessKeyId>test-only</AccessKeyId><SecretAccessKey>test-only</SecretAccessKey>
				<SessionToken>mock-sts-session</SessionToken><Expiration>2099-01-01T00:00:00Z</Expiration>
				</Credentials></AssumeRoleWithWebIdentityResult></AssumeRoleWithWebIdentityResponse>`)
		case "secretsmanager.us-west-2.amazonaws.com":
			if r.Header.Get("X-Amz-Security-Token") != "mock-sts-session" {
				t.Error("missing temporary session")
			}
			fmt.Fprint(w, `{"SecretString":"test"}`)
		default:
			t.Error("unexpected destination")
		}
	}))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := p.Do(t.Context(), "secret", secret, "get", contract.Request{}); err != nil {
		t.Fatal(err)
	}
}

func TestBucket(t *testing.T) {
	const key = "images/雪 +%2F.bin"
	data := []byte{0, 255, 254, 1}
	var methods []string
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Host != bucket+".s3.us-west-2.amazonaws.com" || r.URL.Path != "/"+key {
			t.Fatalf("wrong S3 destination: %s", r.URL)
		}
		methods = append(methods, r.Method)
		switch r.Method {
		case "PUT":
			if (r.Header.Get("If-None-Match") == "*") != (len(methods) == 1) {
				t.Fatal("conditional write header does not match IfAbsent")
			}
			var body io.Reader = r.Body
			if r.Header.Get("Content-Encoding") == "aws-chunked" {
				body = httputil.NewChunkedReader(body)
			}
			raw, err := io.ReadAll(body)
			if err != nil || !bytes.Equal(raw, data) {
				t.Fatal("S3 did not receive the original bytes", err)
			}
		case "GET":
			w.Write(data)
		case "DELETE":
			w.WriteHeader(http.StatusNoContent)
		}
	})
	encoded := base64.StdEncoding.EncodeToString(data)
	for i, action := range []string{"put", "put", "get", "delete"} {
		req := contract.Request{Key: key}
		if action == "put" {
			req.Data, req.IfAbsent = encoded, i == 0
		}
		out, err := p.Do(t.Context(), "bucket", bucket, action, req)
		if err != nil || (action == "get" && out.Data != encoded) {
			t.Fatalf("%s failed: %v", action, err)
		}
	}
	if !slices.Equal(methods, []string{"PUT", "PUT", "GET", "DELETE"}) {
		t.Fatal(methods)
	}
}

func TestBucketList(t *testing.T) {
	const cursor = "next+/=="
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		if r.Method != "GET" || r.URL.Host != bucket+".s3.us-west-2.amazonaws.com" ||
			q.Get("prefix") != "docs/" || q.Get("list-type") != "2" || q.Get("encoding-type") != "url" {
			t.Fatalf("wrong list request: %s", r.URL)
		}
		switch {
		case q.Get("max-keys") == "100" && !q.Has("continuation-token"):
			fmt.Fprintf(w, `<ListBucketResult><EncodingType>url</EncodingType><Contents><Key>docs/a%%20%%2B%%25</Key><Size>19</Size></Contents><IsTruncated>true</IsTruncated><NextContinuationToken>%s</NextContinuationToken></ListBucketResult>`, cursor)
		case q.Get("max-keys") == "1000" && q.Get("continuation-token") == cursor:
			fmt.Fprint(w, `<ListBucketResult><IsTruncated>false</IsTruncated></ListBucketResult>`)
		default:
			t.Fatalf("wrong page or limit: %s", r.URL)
		}
	})
	req := contract.Request{Prefix: "docs/"}
	out, err := p.Do(t.Context(), "bucket", bucket, "list", req)
	if err != nil || out.Cursor != cursor || !slices.Equal(out.Items, []contract.Object{{Key: "docs/a +%", Size: 19}}) {
		t.Fatalf("first page: %+v, %v", out, err)
	}
	req.Cursor, req.Limit = out.Cursor, 1000
	out, err = p.Do(t.Context(), "bucket", bucket, "list", req)
	if err != nil || out.Cursor != "" || len(out.Items) != 0 {
		t.Fatalf("final page: %+v, %v", out, err)
	}
}

func TestMessaging(t *testing.T) {
	data := base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{0, 255, 254, 42}, maxMessageBytes/4))
	var body, receipt string
	var calls []string
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "POST" {
			t.Fatal(r.Method)
		}
		if r.URL.Host == "sns.us-west-2.amazonaws.com" {
			if err := r.ParseForm(); err != nil || r.PostForm.Get("Action") != "Publish" || r.PostForm.Get("TopicArn") != topic {
				t.Fatal("wrong SNS action or topic", err)
			}
			body = r.PostForm.Get("Message")
			if body != data {
				t.Fatal("SNS message differs from the base64 payload")
			}
			calls = append(calls, "Publish")
			fmt.Fprint(w, `<PublishResponse><PublishResult><MessageId>sns-id</MessageId></PublishResult></PublishResponse>`)
			return
		}
		var in struct {
			QueueUrl, ReceiptHandle              string
			MaxNumberOfMessages, WaitTimeSeconds int
			VisibilityTimeout                    *int
		}
		if err := json.NewDecoder(r.Body).Decode(&in); err != nil || r.URL.Host != "sqs.us-west-2.amazonaws.com" || in.QueueUrl != queue {
			t.Fatal("wrong SQS request", err)
		}
		action := strings.TrimPrefix(r.Header.Get("X-Amz-Target"), "AmazonSQS.")
		calls = append(calls, action)
		switch action {
		case "ReceiveMessage":
			if in.MaxNumberOfMessages != 1 || in.WaitTimeSeconds != 0 {
				t.Fatal("expected a short poll for exactly one message")
			}
			if body != "" {
				receipt = fmt.Sprintf("receipt+/=%d", len(calls))
				fmt.Fprintf(w, `{"Messages":[{"MessageId":"sqs-id","ReceiptHandle":%q,"Body":%q}]}`, receipt, body)
				return
			}
		case "ChangeMessageVisibility":
			if in.ReceiptHandle != receipt || in.VisibilityTimeout == nil || *in.VisibilityTimeout != 0 {
				t.Fatal("retry must immediately release the latest receipt")
			}
		case "DeleteMessage":
			if in.ReceiptHandle != receipt {
				t.Fatal("ack must delete by the latest receipt, not the ID")
			}
			body = ""
		default:
			t.Fatalf("unexpected SQS operation %q", action)
		}
		fmt.Fprint(w, `{}`)
	})
	out, err := p.Do(t.Context(), "topic", topic, "publish", contract.Request{Data: data})
	if err != nil || out.ID != "sns-id" {
		t.Fatal("publish failed", err)
	}
	for _, action := range []string{"retry", "ack"} {
		msg, err := p.Do(t.Context(), "subscription", queue, "pull", contract.Request{})
		if err != nil || msg.ID != "sqs-id" || msg.Token != receipt || msg.Data != data {
			t.Fatal("wrong pull result", err)
		}
		if _, err := p.Do(t.Context(), "subscription", queue, action, contract.Request{Token: msg.Token}); err != nil {
			t.Fatal(action, err)
		}
	}
	if _, err := p.Do(t.Context(), "subscription", queue, "pull", contract.Request{}); err != contract.ErrNotFound {
		t.Fatal("empty pull", err)
	}
	if !slices.Equal(calls, []string{"Publish", "ReceiveMessage", "ChangeMessageVisibility", "ReceiveMessage", "DeleteMessage", "ReceiveMessage"}) {
		t.Fatal(calls)
	}
}

func TestSecretCurrentVersion(t *testing.T) {
	for _, tc := range []struct{ wire, want string }{
		{`{"SecretString":"test"}`, "dGVzdA=="},
		{`{"SecretBinary":"AP8="}`, "AP8="},
	} {
		p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
			var in map[string]string
			if err := json.NewDecoder(r.Body).Decode(&in); err != nil || len(in) != 1 || in["SecretId"] != secret ||
				r.URL.Host != "secretsmanager.us-west-2.amazonaws.com" || r.Header.Get("X-Amz-Target") != "secretsmanager.GetSecretValue" {
				t.Fatal("expected GetSecretValue by ARN without a version", err)
			}
			fmt.Fprint(w, tc.wire)
		})
		out, err := p.Do(t.Context(), "secret", secret, "get", contract.Request{})
		if err != nil || out.Data != tc.want {
			t.Fatal("wrong secret result", err)
		}
	}
}
