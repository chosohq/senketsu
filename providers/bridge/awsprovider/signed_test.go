package awsprovider

import (
	"encoding/base64"
	"net/http"
	"net/url"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestPresignedObjects(t *testing.T) {
	p := testProvider(t, func(http.ResponseWriter, *http.Request) { t.Fatal("unexpected object request") })
	for _, action := range []string{"sign-upload", "sign-download"} {
		for _, seconds := range []int{0, -1, 604801} {
			if _, err := p.Do(t.Context(), "bucket", bucket, action, contract.Request{Key: "x", TTL: seconds}); err != contract.ErrInvalid {
				t.Fatal("invalid lifetime accepted")
			}
		}
		req := contract.Request{Key: "invoices/a ?#%+é", TTL: 3600}
		resp, err := p.Do(t.Context(), "bucket", bucket, action, req)
		if err != nil {
			t.Fatal(err)
		}
		raw, err := base64.StdEncoding.DecodeString(resp.Data)
		u, parseErr := url.Parse(string(raw))
		if err != nil || parseErr != nil || u.Scheme != "https" || u.Host != bucket+".s3.us-west-2.amazonaws.com" || u.Path != "/"+req.Key {
			t.Fatal("unexpected object address")
		}
		q := u.Query()
		if q.Get("X-Amz-Expires") != "3600" || q.Get("X-Amz-SignedHeaders") != "host" || q.Get("X-Amz-Signature") == "" {
			t.Fatal("unexpected signature parameters")
		}
	}
}
