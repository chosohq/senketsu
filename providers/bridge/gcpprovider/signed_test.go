package gcpprovider

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestSignWithBoundIdentityOnly(t *testing.T) {
	const email = "bucket-reader@shop-dev.iam.gserviceaccount.com"
	requests := 0
	sign := func(w http.ResponseWriter, r *http.Request) {
		requests++
		if r.Method != http.MethodPost || r.URL.Host != "iamcredentials.googleapis.com" ||
			r.URL.Path != "/v1/projects/-/serviceAccounts/"+email+":signBlob" {
			t.Fatal("unexpected signing destination")
		}
		var input struct{ Payload string }
		if json.NewDecoder(r.Body).Decode(&input) != nil {
			t.Fatal("invalid signing body")
		}
		data, err := base64.StdEncoding.DecodeString(input.Payload)
		if err != nil || !strings.HasPrefix(string(data), "GOOG4-RSA-SHA256\n") {
			t.Fatal("expected a v4 signing request")
		}
		fmt.Fprint(w, `{"signedBlob":"dGVzdA=="}`)
	}
	req := contract.Request{Key: "reports/a ?#%+é", TTL: 604800}
	t.Setenv("SENKETSU_GCS_SIGNER", "")
	if _, err := stub(t, sign).Do(t.Context(), "bucket", bucket, "sign-download", req); err != contract.ErrForbidden {
		t.Fatal("missing signing identity accepted")
	}
	t.Setenv("SENKETSU_GCS_SIGNER", email)
	p := stub(t, sign)
	for _, action := range []string{"sign-upload", "sign-download"} {
		resp, err := p.Do(t.Context(), "bucket", bucket, action, req)
		if err != nil {
			t.Fatal(err)
		}
		raw, err := base64.StdEncoding.DecodeString(resp.Data)
		u, parseErr := url.Parse(string(raw))
		if err != nil || parseErr != nil || u.Scheme != "https" || u.Host != "storage.googleapis.com" || u.Path != "/"+bucket+"/"+req.Key {
			t.Fatal("unexpected signed URL")
		}
		if u.Query().Get("X-Goog-Expires") != "604800" || u.Query().Get("X-Goog-Signature") == "" {
			t.Fatal("unexpected expiry or empty signature")
		}
	}
	if requests != 2 {
		t.Fatal("expected one signing call per URL")
	}
}
