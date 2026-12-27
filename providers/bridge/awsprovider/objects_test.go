package awsprovider

import (
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestS3ObjectRevisions(t *testing.T) {
	const key = "p/a +%?#"
	const version = "v+/="
	const tag = `"abc"`
	step := 0
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		step++
		if r.URL.Path != "/"+key || r.URL.Host != bucket+".s3.us-west-2.amazonaws.com" {
			t.Fatal("wrong object destination")
		}
		if r.Body != nil {
			if _, err := io.Copy(io.Discard, r.Body); err != nil {
				t.Fatal("could not consume request body")
			}
		}
		switch step {
		case 1:
			if r.Method != "PUT" || r.Header.Get("If-None-Match") != "*" || r.Header.Get("If-Match") != "" ||
				r.Header.Get("Content-Type") != "text/plain" || r.Header.Get("Cache-Control") != "private" ||
				r.Header.Get("X-Amz-Meta-Owner") != "team" {
				t.Fatal("wrong create conditions or headers")
			}
			w.Header().Set("ETag", tag)
			w.Header().Set("X-Amz-Version-Id", version)
		case 2, 3:
			if r.Method != "HEAD" || (step == 2 && r.URL.Query().Get("versionId") != version) ||
				(step == 3 && (r.Header.Get("If-Match") != tag || r.URL.Query().Has("versionId"))) {
				t.Fatal("wrong HEAD conditions or version")
			}
			w.Header().Set("Content-Length", "6")
			w.Header().Set("Content-Type", "text/plain")
			w.Header().Set("Cache-Control", "private")
			w.Header().Set("X-Amz-Meta-Owner", "team")
			w.Header().Set("X-Amz-Version-Id", version)
			w.Header().Set("ETag", tag)
			w.Header().Set("Last-Modified", "Mon, 02 Jan 2006 15:04:05 GMT")
		case 4:
			if r.Method != "PUT" || r.Header.Get("X-Amz-Copy-Source") != bucket+"/p/a%20%2B%25%3F%23" ||
				r.Header.Get("X-Amz-Copy-Source-If-Match") != tag || r.Header.Get("If-Match") != tag ||
				r.Header.Get("X-Amz-Metadata-Directive") != "REPLACE" || r.Header.Get("X-Amz-Meta-Editor") != "staff" ||
				r.Header.Get("X-Amz-Meta-Owner") != "" || r.Header.Get("Content-Type") != "text/plain" ||
				r.Header.Get("Cache-Control") != "private" {
				t.Fatal("metadata replacement must condition both sides of the self-copy")
			}
			w.Header().Set("X-Amz-Version-Id", "v2")
			fmt.Fprint(w, `<CopyObjectResult><ETag>"abc"</ETag></CopyObjectResult>`)
		case 5, 6:
			if r.Method != "PUT" || r.Header.Get("If-Match") != tag || r.Header.Get("If-None-Match") != "" ||
				r.Header.Get("X-Amz-Copy-Source") != "" {
				t.Fatal("expected provider-side content condition")
			}
			if step == 6 {
				w.WriteHeader(http.StatusPreconditionFailed)
				fmt.Fprint(w, `<Error><Code>PreconditionFailed</Code><Message>private</Message></Error>`)
				return
			}
			w.Header().Set("ETag", `"def"`)
			w.Header().Set("X-Amz-Version-Id", "v3")
		case 7:
			if r.Method != "DELETE" || r.Header.Get("If-Match") != `"def"` || r.URL.Query().Has("versionId") {
				t.Fatal("expected matched delete of live key")
			}
			w.WriteHeader(http.StatusNoContent)
		case 8, 9:
			if r.Method != "GET" || r.URL.Query().Get("versionId") != version {
				t.Fatal("expected exact historical version")
			}
			w.Header().Set("X-Amz-Version-Id", version)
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
			if r.Method != "DELETE" || r.URL.Query().Get("versionId") != version || r.Header.Get("If-Match") != "" {
				t.Fatal("expected exact version deletion")
			}
			w.WriteHeader(http.StatusNoContent)
		default:
			t.Fatal("unexpected extra request")
		}
	})
	h := &contract.ObjectHeaders{ContentType: "text/plain", CacheControl: "private", Metadata: map[string]string{"owner": "team"}}
	create := contract.Request{Key: key, Data: "YWJjZGVm", Headers: h, IfAbsent: true}
	first, err := p.Do(t.Context(), "bucket", bucket, "create-with-attrs", create)
	if err != nil || first.Written == nil || first.Written.Revision != "s3:abc" || first.Written.Version != version {
		t.Fatal("failed to capture S3 creation revision", err)
	}
	historical := contract.Request{Key: key, Version: version}
	meta, err := p.Do(t.Context(), "bucket", bucket, "attrs-version", historical)
	if err != nil || meta.Attrs == nil || meta.Attrs.Size != 6 || meta.Attrs.Metadata["owner"] != "team" ||
		meta.Attrs.Modified != 1136214245 || meta.Attrs.Revision != *first.Written {
		t.Fatal("wrong S3 metadata", err)
	}
	change := contract.Request{Key: key, IfMatch: first.Written.Revision, Headers: &contract.ObjectHeaders{Metadata: map[string]string{"editor": "staff"}}}
	edited, err := p.Do(t.Context(), "bucket", bucket, "replace-metadata-if-match", change)
	if err != nil || edited.Written == nil || edited.Written.Version != "v2" || edited.Written.Revision != first.Written.Revision {
		t.Fatal("metadata update changed content revision", err)
	}
	replace := contract.Request{Key: key, Data: "eA==", Headers: h, IfMatch: first.Written.Revision}
	now, err := p.Do(t.Context(), "bucket", bucket, "put-if-match", replace)
	if err != nil || now.Written == nil || now.Written.Revision != "s3:def" {
		t.Fatal("content update did not advance ETag", err)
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
		t.Fatal("historical range failed", err)
	}
	if out, err := p.Do(t.Context(), "bucket", bucket, "get-version", historical); err != nil || out.Data != create.Data {
		t.Fatal("historical bytes unavailable", err)
	}
	if _, err = p.Do(t.Context(), "bucket", bucket, "delete-version", historical); err != nil || step != 10 {
		t.Fatal("version delete failed", err)
	}
}

func TestS3VersionPages(t *testing.T) {
	count := 0
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		count++
		q := r.URL.Query()
		if r.Method != "GET" || !q.Has("versions") || q.Get("prefix") != "p/" || q.Get("max-keys") != "2" || q.Get("encoding-type") != "url" {
			t.Fatal("wrong history request")
		}
		if count == 1 {
			fmt.Fprint(w, `<ListVersionsResult><EncodingType>url</EncodingType><IsTruncated>true</IsTruncated>
			<Version><Key>p/a%20b</Key><VersionId>v1</VersionId><Size>6</Size></Version>
			<DeleteMarker><Key>p/a%20b</Key><VersionId>v2+/=</VersionId></DeleteMarker>
			<NextKeyMarker>p/a%20b</NextKeyMarker><NextVersionIdMarker>v2+/=</NextVersionIdMarker>
			</ListVersionsResult>`)
		} else {
			if q.Get("key-marker") != "p/a b" || q.Get("version-id-marker") != "v2+/=" {
				t.Fatal("incomplete page cursor")
			}
			fmt.Fprint(w, `<ListVersionsResult><IsTruncated>false</IsTruncated></ListVersionsResult>`)
		}
	})
	req := contract.Request{Prefix: "p/", Limit: 2}
	page, err := p.Do(t.Context(), "bucket", bucket, "list-versions", req)
	if err != nil || page.History == nil || len(page.History.Items) != 2 || page.History.Items[0].Key != "p/a b" ||
		page.History.Items[0].Size != 6 || !page.History.Items[1].DeleteMarker || page.History.Cursor == "" {
		t.Fatal("invalid first version page", err)
	}
	req.Cursor = page.History.Cursor
	last, err := p.Do(t.Context(), "bucket", bucket, "list-versions", req)
	if err != nil || last.History == nil || last.History.Cursor != "" || len(last.History.Items) != 0 || count != 2 {
		t.Fatal("invalid final version page", err)
	}
}

func TestS3RejectedSelections(t *testing.T) {
	calls := 0
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		calls++
		switch r.Method {
		case "GET":
			if r.Header.Get("Range") != "bytes=-3" {
				t.Fatal("wrong suffix range")
			}
			if calls == 1 {
				fmt.Fprint(w, "ignored")
			} else {
				w.WriteHeader(http.StatusRequestedRangeNotSatisfiable)
			}
		case "DELETE":
			w.WriteHeader(http.StatusNotFound)
		case "HEAD":
			w.Header().Set("ETag", `"*"`)
			w.Header().Set("Last-Modified", "Mon, 02 Jan 2006 15:04:05 GMT")
			w.Header().Set("Content-Length", "6")
		}
	})
	r := contract.Request{Key: "key", Range: &contract.ByteRange{Length: 3, Suffix: true}}
	for _, want := range []error{contract.ErrUnavailable, contract.ErrInvalid} {
		if out, err := p.Do(t.Context(), "bucket", bucket, "get-range", r); err != want || out.Data != "" {
			t.Fatal("range response not rejected", err)
		}
	}
	if _, err := p.Do(t.Context(), "bucket", bucket, "delete-if-match", contract.Request{Key: "key", IfMatch: "s3:abc"}); err != contract.ErrPrecondition {
		t.Fatal("missing object should fail the condition", err)
	}
	if _, err := p.Do(t.Context(), "bucket", bucket, "attrs", contract.Request{Key: "key"}); err != contract.ErrUnavailable {
		t.Fatal("accepted unsafe ETag")
	}
	for _, bad := range []string{"gcs:4", "s3:*", "s3:a,b", "s3:x\r\nPrivate: value", "s3:" + strings.Repeat("a", 129)} {
		if _, err := p.Do(t.Context(), "bucket", bucket, "delete-if-match", contract.Request{Key: "key", IfMatch: bad}); err != contract.ErrInvalid {
			t.Fatal("unsafe conditional header accepted")
		}
	}
	if calls != 4 {
		t.Fatal("expected exactly four requests")
	}
}

func TestS3CreateRace(t *testing.T) {
	var created atomic.Bool
	p := testProvider(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "PUT" || r.Header.Get("If-None-Match") != "*" {
			t.Error("not an atomic create")
		}
		if _, err := io.Copy(io.Discard, r.Body); err != nil {
			t.Error("could not consume request body")
		}
		if !created.CompareAndSwap(false, true) {
			w.WriteHeader(http.StatusPreconditionFailed)
		}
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
