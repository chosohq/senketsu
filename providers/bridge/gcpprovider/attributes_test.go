package gcpprovider

import (
	"encoding/json"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestGCSServingHeadersAndSparseEdits(t *testing.T) {
	const info = `{"name":"k","generation":"42","metageneration":"3","size":"1","updated":"2006-01-02T15:04:05Z","contentType":"text/plain","cacheControl":"private","contentDisposition":"inline","metadata":{"a-b_c9":"x y","0":"keep"}}`
	patches := 0
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		query := r.URL.Query()
		switch r.Method {
		case "POST":
			_, params, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
			if err != nil || query.Get("ifGenerationMatch") != "42" {
				t.Fatal("invalid upload", err)
			}
			reader := multipart.NewReader(r.Body, params["boundary"])
			part, err := reader.NextPart()
			if err != nil {
				t.Fatal(err)
			}
			var obj struct {
				ContentType, CacheControl, ContentDisposition string
				Metadata                                      map[string]string
			}
			if json.NewDecoder(part).Decode(&obj) != nil || obj.ContentType != "text/plain" ||
				obj.CacheControl != "private" || obj.ContentDisposition != "inline" || obj.Metadata["a-b_c9"] != "x y" || obj.Metadata["0"] != "keep" {
				t.Fatal("wrong multipart fields", obj)
			}
			part, err = reader.NextPart()
			if err != nil {
				t.Fatal(err)
			}
			if raw, err := io.ReadAll(part); err != nil || string(raw) != "x" {
				t.Fatal("wrong bytes", err)
			}
		case "GET":
			if !strings.Contains(query.Get("fields"), "contentDisposition") {
				t.Fatal("missing disposition projection")
			}
			if query.Get("ifGenerationMatch") == "41" {
				w.WriteHeader(http.StatusPreconditionFailed)
				fmt.Fprint(w, `{"error":{"message":"stale"}}`)
				return
			}
		case "PATCH":
			if query.Get("ifGenerationMatch") != "42" || query.Get("ifMetagenerationMatch") != "3" {
				t.Fatal("missing patch condition")
			}
			expected := []string{
				`{"cacheControl":"no-store","contentDisposition":null}`,
				`{"metadata":{"a-b_c9":null,"0":"new"}}`,
				`{"contentType":"application/octet-stream","cacheControl":null,"metadata":{"a-b_c9":null,"0":null}}`,
			}
			checkJSON(t, r, expected[patches])
			patches++
		default:
			t.Fatal("unexpected operation")
		}
		fmt.Fprint(w, info)
	})
	upload := contract.Request{Key: "k", Data: "eA==", IfMatch: "gcs:42", Headers: &contract.ObjectHeaders{
		ContentType: "text/plain", CacheControl: "private", ContentDisposition: "inline", Metadata: map[string]string{"a-b_c9": "x y", "0": "keep"},
	}}
	if _, err := p.Do(t.Context(), "bucket", bucket, "put-if-match", upload); err != nil {
		t.Fatal(err)
	}
	if out, err := p.Do(t.Context(), "bucket", bucket, "attrs", contract.Request{Key: "k"}); err != nil || out.Attrs == nil ||
		out.Attrs.ContentDisposition != "inline" || out.Attrs.Metadata["a-b_c9"] != "x y" {
		t.Fatal("missing attributes", err)
	}
	empty, cache := "", "no-store"
	change := contract.Request{Key: "k", IfMatch: "gcs:41", Patch: &contract.ObjectPatch{CacheControl: &cache, ContentDisposition: &empty}}
	edit := func() error {
		_, err := p.Do(t.Context(), "bucket", bucket, "replace-metadata-if-match", change)
		return err
	}
	if err := edit(); err != contract.ErrPrecondition || patches != 0 {
		t.Fatal("stale edit", err)
	}
	change.IfMatch = upload.IfMatch
	if err := edit(); err != nil {
		t.Fatal(err)
	}
	change.Patch = &contract.ObjectPatch{Metadata: map[string]string{"0": "new"}}
	if err := edit(); err != nil {
		t.Fatal(err)
	}
	change.Patch = &contract.ObjectPatch{ContentType: &empty, CacheControl: &empty, Metadata: map[string]string{}}
	if err := edit(); err != nil || patches != 3 {
		t.Fatal("clear failed", err)
	}
}
