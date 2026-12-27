package gcpprovider

import (
	"encoding/json"
	"fmt"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"sync/atomic"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestGCSObjectRevisions(t *testing.T) {
	const key = "p/a ?%"
	const path = "/storage/v1/b/" + bucket + "/o/p%2Fa%20%3F%25"
	const meta = `{"name":"p/a ?%","generation":"42","metageneration":"7","size":"6","contentType":"text/plain","cacheControl":"private","metadata":{"owner":"team"},"updated":"2006-01-02T15:04:05.123Z"}`
	step := 0
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		step++
		q := r.URL.Query()
		switch step {
		case 1, 5, 6:
			checkURL(t, r, "POST", "storage", "/upload/storage/v1/b/"+bucket+"/o")
			want := "42"
			if step == 1 {
				want = "0"
			}
			if q.Get("ifGenerationMatch") != want || q.Has("generation") || q.Get("uploadType") != "multipart" {
				t.Fatal("wrong generation condition")
			}
			_, params, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
			if err != nil {
				t.Fatal("bad multipart request")
			}
			parts := multipart.NewReader(r.Body, params["boundary"])
			part, err := parts.NextPart()
			if err != nil {
				t.Fatal("missing upload metadata")
			}
			var attrs struct {
				Name, ContentType, CacheControl string
				Metadata                        map[string]string
			}
			if json.NewDecoder(part).Decode(&attrs) != nil || attrs.Name != key || attrs.ContentType != "text/plain" ||
				attrs.CacheControl != "private" || attrs.Metadata["owner"] != "team" {
				t.Fatal("wrong upload metadata")
			}
			body, err := parts.NextPart()
			if err != nil || body.Header.Get("Content-Type") != "text/plain" {
				t.Fatal("wrong media type")
			}
			raw, err := io.ReadAll(body)
			if err != nil || (step == 1 && string(raw) != "abcdef") || (step != 1 && string(raw) != "x") {
				t.Fatal("wrong object bytes")
			}
			if step == 6 {
				w.WriteHeader(http.StatusPreconditionFailed)
				fmt.Fprint(w, `{"error":{"message":"private diagnostics"}}`)
				return
			}
			if step == 5 {
				fmt.Fprint(w, `{"name":"p/a ?%","generation":"43"}`)
				return
			}
			fmt.Fprint(w, meta)
		case 2, 3:
			checkURL(t, r, "GET", "storage", path)
			if q.Get("alt") != "json" || (step == 2 && q.Get("generation") != "42") ||
				(step == 3 && (q.Get("ifGenerationMatch") != "42" || q.Has("generation"))) {
				t.Fatal("wrong metadata selection")
			}
			fmt.Fprint(w, meta)
		case 4:
			checkURL(t, r, "PATCH", "storage", path)
			if q.Get("ifGenerationMatch") != "42" || q.Get("ifMetagenerationMatch") != "7" || q.Has("generation") {
				t.Fatal("metadata patch must condition live content and current metadata")
			}
			checkJSON(t, r, `{"metadata":{"owner":null,"editor":"staff"}}`)
			fmt.Fprint(w, `{"name":"p/a ?%","generation":"42"}`)
		case 7:
			checkURL(t, r, "DELETE", "storage", path)
			if q.Get("ifGenerationMatch") != "43" || q.Has("generation") {
				t.Fatal("expected conditional live delete")
			}
			w.WriteHeader(http.StatusNoContent)
		case 8, 9:
			checkURL(t, r, "GET", "storage", path)
			if q.Get("alt") != "media" || q.Get("generation") != "42" || r.Header.Get("Accept-Encoding") != "gzip" {
				t.Fatal("wrong version media request")
			}
			w.Header().Set("X-Goog-Generation", "42")
			if step == 8 {
				if r.Header.Get("Range") != "bytes=1-3" {
					t.Fatal("wrong byte range")
				}
				w.Header().Set("Content-Range", "bytes 1-3/6")
				w.WriteHeader(http.StatusPartialContent)
				fmt.Fprint(w, "bcd")
				return
			}
			fmt.Fprint(w, "abcdef")
		case 10:
			checkURL(t, r, "DELETE", "storage", path)
			if q.Get("generation") != "42" || q.Has("ifGenerationMatch") {
				t.Fatal("wrong version delete")
			}
			w.WriteHeader(http.StatusNoContent)
		default:
			t.Fatal("unexpected extra request")
		}
	})
	h := &contract.ObjectHeaders{ContentType: "text/plain", CacheControl: "private", Metadata: map[string]string{"owner": "team"}}
	create := contract.Request{Key: key, Data: "YWJjZGVm", Headers: h, IfAbsent: true}
	first, err := p.Do(t.Context(), "bucket", bucket, "create-with-attrs", create)
	if err != nil || first.Written == nil || first.Written.Revision != "gcs:42" || first.Written.Version != "42" {
		t.Fatal("missing creation generation", err)
	}
	historical := contract.Request{Key: key, Version: "42"}
	info, err := p.Do(t.Context(), "bucket", bucket, "attrs-version", historical)
	if err != nil || info.Attrs == nil || info.Attrs.Size != 6 || info.Attrs.Modified != 1136214245 ||
		info.Attrs.Revision != *first.Written || info.Attrs.Metadata["owner"] != "team" {
		t.Fatal("wrong object attributes", err)
	}
	edit := contract.Request{Key: key, IfMatch: first.Written.Revision, Headers: &contract.ObjectHeaders{Metadata: map[string]string{"editor": "staff"}}}
	updated, err := p.Do(t.Context(), "bucket", bucket, "replace-metadata-if-match", edit)
	if err != nil || updated.Written == nil || *updated.Written != *first.Written {
		t.Fatal("metadata changed the content revision", err)
	}
	replace := contract.Request{Key: key, IfMatch: first.Written.Revision, Headers: h, Data: "eA=="}
	now, err := p.Do(t.Context(), "bucket", bucket, "put-if-match", replace)
	if err != nil || now.Written == nil || now.Written.Revision != "gcs:43" {
		t.Fatal("content update did not advance the generation", err)
	}
	if _, err = p.Do(t.Context(), "bucket", bucket, "put-if-match", replace); err != contract.ErrPrecondition {
		t.Fatal("stale content should fail", err)
	}
	if _, err = p.Do(t.Context(), "bucket", bucket, "delete-if-match", contract.Request{Key: key, IfMatch: now.Written.Revision}); err != nil {
		t.Fatal(err)
	}
	part := historical
	part.Range = &contract.ByteRange{Offset: 1, Length: 3}
	if out, err := p.Do(t.Context(), "bucket", bucket, "get-version", part); err != nil || out.Data != "YmNk" {
		t.Fatal("wrong historical range", err)
	}
	if out, err := p.Do(t.Context(), "bucket", bucket, "get-version", historical); err != nil || out.Data != create.Data {
		t.Fatal("historical bytes unavailable", err)
	}
	if _, err = p.Do(t.Context(), "bucket", bucket, "delete-version", historical); err != nil || step != 10 {
		t.Fatal("historical delete failed", err)
	}
}

func TestGCSVersionPages(t *testing.T) {
	calls := 0
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		calls++
		checkURL(t, r, "GET", "storage", "/storage/v1/b/"+bucket+"/o")
		q := r.URL.Query()
		if q.Get("prefix") != "p/" || q.Get("versions") != "true" || q.Get("maxResults") != "2" || q.Get("fields") != "items(name,size,generation),nextPageToken" {
			t.Fatal("wrong versions request")
		}
		if calls == 1 {
			fmt.Fprint(w, `{"items":[{"name":"p/a","generation":"42","size":"6"}],"nextPageToken":"next+/="}`)
		} else {
			if q.Get("pageToken") != "next+/=" {
				t.Fatal("wrong version cursor")
			}
			fmt.Fprint(w, `{}`)
		}
	})
	req := contract.Request{Prefix: "p/", Limit: 2}
	page, err := p.Do(t.Context(), "bucket", bucket, "list-versions", req)
	if err != nil || page.History == nil || len(page.History.Items) != 1 || page.History.Items[0].Version != "42" ||
		page.History.Items[0].DeleteMarker || page.History.Cursor != "next+/=" {
		t.Fatal("invalid version page", err)
	}
	req.Cursor = page.History.Cursor
	last, err := p.Do(t.Context(), "bucket", bucket, "list-versions", req)
	if err != nil || last.History == nil || last.History.Cursor != "" || len(last.History.Items) != 0 || calls != 2 {
		t.Fatal("wrong final version page", err)
	}
}

func TestGCSRejectedSelections(t *testing.T) {
	calls := 0
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		calls++
		switch calls {
		case 1, 2:
			if r.Header.Get("Range") != "bytes=-3" {
				t.Fatal("wrong suffix range")
			}
			if calls == 1 {
				fmt.Fprint(w, "ignored")
			} else {
				w.WriteHeader(http.StatusRequestedRangeNotSatisfiable)
			}
		case 3:
			w.WriteHeader(http.StatusNotFound)
		case 4:
			w.Header().Set("X-Goog-Generation", "43")
			fmt.Fprint(w, "wrong version")
		case 5:
			fmt.Fprint(w, `{"name":"key","generation":"42","updated":"2006-01-02T15:04:05Z","metadata":{"bad":"a\nb"}}`)
		default:
			t.Fatal("unexpected request")
		}
	})
	r := contract.Request{Key: "key", Range: &contract.ByteRange{Length: 3, Suffix: true}}
	for _, want := range []error{contract.ErrUnavailable, contract.ErrInvalid} {
		if out, err := p.Do(t.Context(), "bucket", bucket, "get-range", r); err != want || out.Data != "" {
			t.Fatal("range response not rejected", err)
		}
	}
	if _, err := p.Do(t.Context(), "bucket", bucket, "delete-if-match", contract.Request{Key: "key", IfMatch: "gcs:42"}); err != contract.ErrPrecondition {
		t.Fatal("missing object should fail the condition", err)
	}
	if out, err := p.Do(t.Context(), "bucket", bucket, "get-version", contract.Request{Key: "key", Version: "42"}); err != contract.ErrUnavailable || out.Data != "" {
		t.Fatal("accepted mismatched generation")
	}
	if _, err := p.Do(t.Context(), "bucket", bucket, "attrs", contract.Request{Key: "key"}); err != contract.ErrUnavailable {
		t.Fatal("accepted unsafe metadata")
	}
	for _, bad := range []string{"s3:abc", "gcs:0", "gcs:01", "gcs:-1", "gcs:9223372036854775808"} {
		if _, err := p.Do(t.Context(), "bucket", bucket, "delete-if-match", contract.Request{Key: "key", IfMatch: bad}); err != contract.ErrInvalid {
			t.Fatal("accepted invalid generation")
		}
	}
	for _, bad := range []string{"0", "01", "-1", "9223372036854775808", "*"} {
		if _, err := p.Do(t.Context(), "bucket", bucket, "delete-version", contract.Request{Key: "key", Version: bad}); err != contract.ErrInvalid {
			t.Fatal("accepted invalid version")
		}
	}
}

func TestGCSCreateRace(t *testing.T) {
	var created atomic.Bool
	p := stub(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "POST" || r.URL.Query().Get("ifGenerationMatch") != "0" {
			t.Error("not an atomic create")
		}
		if _, err := io.Copy(io.Discard, r.Body); err != nil {
			t.Error("could not consume request body")
		}
		if !created.CompareAndSwap(false, true) {
			w.WriteHeader(http.StatusPreconditionFailed)
			return
		}
		fmt.Fprint(w, `{}`)
	})
	results := make(chan error, 2)
	for _, data := range []string{"YQ==", "Yg=="} {
		go func() {
			_, err := p.Do(t.Context(), "bucket", bucket, "put", contract.Request{Key: "k", Data: data, IfAbsent: true})
			results <- err
		}()
	}
	a, b := <-results, <-results
	if !((a == nil && b == contract.ErrExists) || (b == nil && a == contract.ErrExists)) {
		t.Fatal("expected one successful create and one conflict", a, b)
	}
}
