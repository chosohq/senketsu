package awsprovider

import (
	"fmt"
	"io"
	"net/http"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestS3ServingHeadersAndSparseEdits(t *testing.T) {
	stored := make(http.Header)
	writes := 0
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Body != nil {
			if _, err := io.Copy(io.Discard, r.Body); err != nil {
				t.Fatal(err)
			}
		}
		if r.Header.Get("If-Match") == `"old"` {
			w.WriteHeader(http.StatusPreconditionFailed)
			fmt.Fprint(w, `<Error><Code>PreconditionFailed</Code></Error>`)
			return
		}
		w.Header().Set("ETag", `"abc"`)
		if r.Method == "HEAD" {
			for name, values := range stored {
				w.Header()[name] = values
			}
			w.Header().Set("Content-Length", "1")
			w.Header().Set("Last-Modified", "Mon, 02 Jan 2006 15:04:05 GMT")
			return
		}
		if r.Method != "PUT" || r.Header.Get("If-Match") != `"abc"` {
			t.Fatal("unguarded write")
		}
		writes++
		stored = make(http.Header)
		for _, name := range []string{"Content-Type", "Cache-Control", "Content-Disposition", "X-Amz-Meta-A-b_c9", "X-Amz-Meta-0"} {
			if len(r.Header.Values(name)) > 0 {
				stored.Set(name, r.Header.Get(name))
			}
		}
		if writes > 1 {
			if r.Header.Get("X-Amz-Copy-Source-If-Match") != `"abc"` || r.Header.Get("X-Amz-Metadata-Directive") != "REPLACE" {
				t.Fatal("unguarded copy")
			}
			fmt.Fprint(w, `<CopyObjectResult><ETag>"abc"</ETag></CopyObjectResult>`)
		}
	})
	read := func() contract.ObjectHeaders {
		t.Helper()
		resp, err := p.Do(t.Context(), "bucket", bucket, "attrs", contract.Request{Key: "k"})
		if err != nil || resp.Attrs == nil {
			t.Fatal("missing attributes", err)
		}
		return resp.Attrs.ObjectHeaders
	}
	headers := &contract.ObjectHeaders{ContentType: "text/plain", CacheControl: "private", ContentDisposition: "inline",
		Metadata: map[string]string{"a-b_c9": "x y", "0": "keep"}}
	upload := contract.Request{Key: "k", Data: "eA==", IfMatch: "s3:abc", Headers: headers}
	if _, err := p.Do(t.Context(), "bucket", bucket, "put-if-match", upload); err != nil {
		t.Fatal(err)
	}
	if h := read(); h.ContentDisposition != "inline" || h.Metadata["a-b_c9"] != "x y" || len(h.Metadata) != 2 {
		t.Fatal(h)
	}
	cache, empty := "no-store", ""
	change := contract.Request{Key: "k", IfMatch: "s3:old", Patch: &contract.ObjectPatch{CacheControl: &cache, ContentDisposition: &empty}}
	edit := func() error {
		_, err := p.Do(t.Context(), "bucket", bucket, "replace-metadata-if-match", change)
		return err
	}
	if err := edit(); err != contract.ErrPrecondition || writes != 1 {
		t.Fatal("stale edit", err)
	}
	change.IfMatch = upload.IfMatch
	if err := edit(); err != nil {
		t.Fatal(err)
	}
	if h := read(); h.ContentType != "text/plain" || h.CacheControl != cache || h.ContentDisposition != "" || len(h.Metadata) != 2 {
		t.Fatal(h)
	}
	change.Patch = &contract.ObjectPatch{ContentType: &empty, Metadata: map[string]string{"0": "new"}}
	if err := edit(); err != nil {
		t.Fatal(err)
	}
	if h := read(); h.ContentType != "application/octet-stream" || h.CacheControl != cache || len(h.Metadata) != 1 || h.Metadata["0"] != "new" {
		t.Fatal(h)
	}
	change.Patch.Metadata = map[string]string{}
	if err := edit(); err != nil || len(read().Metadata) != 0 || writes != 4 {
		t.Fatal("clear failed", err)
	}
}
