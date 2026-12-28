package contract

import (
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

const MaxObjectBytes = 4 << 20

type ByteRange struct {
	Offset int64 `json:"offset"`
	Length int64 `json:"length"`
	Suffix bool  `json:"suffix"`
}

type ObjectHeaders struct {
	ContentType        string            `json:"content_type"`
	CacheControl       string            `json:"cache_control"`
	ContentDisposition string            `json:"content_disposition,omitempty"`
	Metadata           map[string]string `json:"metadata"`
}

type ObjectPatch struct {
	ContentType        *string           `json:"content_type,omitempty"`
	CacheControl       *string           `json:"cache_control,omitempty"`
	ContentDisposition *string           `json:"content_disposition,omitempty"`
	Metadata           map[string]string `json:"metadata,omitzero"`
}

func (p ObjectPatch) ChangesHeaders() bool {
	return p.ContentType != nil || p.CacheControl != nil || p.ContentDisposition != nil
}

func (r Request) AttributePatch() ObjectPatch {
	if r.Patch != nil {
		return *r.Patch
	}
	return ObjectPatch{Metadata: r.Headers.Metadata}
}

type Revision struct {
	Revision string `json:"revision"`
	Version  string `json:"version"`
}

type ObjectAttrs struct {
	Key      string `json:"key"`
	Size     int64  `json:"size"`
	Modified int64  `json:"modified"`
	Revision
	ObjectHeaders
}

type Version struct {
	Key          string `json:"key"`
	Size         int64  `json:"size"`
	Version      string `json:"version"`
	DeleteMarker bool   `json:"delete_marker"`
}

type VersionPage struct {
	Items  []Version `json:"items"`
	Cursor string    `json:"cursor"`
}

var (
	versionID    = regexp.MustCompile(`^[A-Za-z0-9_+./=-]+$`)
	metadataName = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,62}$`)
)

func ValidKey(s string, prefix bool) bool {
	if len(s) > 1024 || !utf8.ValidString(s) || strings.Contains(s, `\`) || strings.HasPrefix(s, "/") || strings.IndexFunc(s, unicode.IsControl) >= 0 {
		return false
	}
	if prefix {
		if s == "" {
			return true
		}
		s = strings.TrimSuffix(s, "/")
	}
	for _, part := range strings.Split(s, "/") {
		if part == "" || part == "." || part == ".." {
			return false
		}
	}
	return true
}

func ValidVersion(s string) bool {
	return len(s) <= 1024 && versionID.MatchString(s)
}

func Generation(s string) (int64, bool) {
	n, err := strconv.ParseInt(s, 10, 64)
	return n, err == nil && n > 0 && strconv.FormatInt(n, 10) == s
}

func ValidRevision(s string) bool {
	if tag, ok := strings.CutPrefix(s, "s3:"); ok {
		return len(tag) <= 128 && ValidVersion(tag)
	}
	generation, ok := strings.CutPrefix(s, "gcs:")
	_, valid := Generation(generation)
	return ok && valid
}

func headerValue(s string) bool {
	if len(s) > 512 || s != strings.TrimSpace(s) {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < 32 || s[i] > 126 {
			return false
		}
	}
	return true
}

func ValidMetadataKey(name string) bool {
	return metadataName.MatchString(name)
}

func validMetadata(metadata map[string]string) bool {
	if len(metadata) > 32 {
		return false
	}
	size := 0
	for key, value := range metadata {
		if !ValidMetadataKey(key) || !headerValue(value) {
			return false
		}
		size += len(key) + len(value)
	}
	return size <= 2048
}

func (h ObjectHeaders) Valid() bool {
	return headerValue(h.ContentType) && headerValue(h.CacheControl) && headerValue(h.ContentDisposition) &&
		h.Metadata != nil && validMetadata(h.Metadata)
}

func (p ObjectPatch) Valid() bool {
	for _, v := range []*string{p.ContentType, p.CacheControl, p.ContentDisposition} {
		if v != nil && !headerValue(*v) {
			return false
		}
	}
	return validMetadata(p.Metadata)
}

func (r Request) ValidObjectOptions(action string) bool {
	if r.Patch != nil {
		return action == "replace-metadata-if-match" && ValidRevision(r.IfMatch) && ValidKey(r.Key, false) &&
			r.Patch.Valid() && r == (Request{Key: r.Key, IfMatch: r.IfMatch, Patch: r.Patch})
	}
	switch action {
	case "get", "put", "delete", "list", "sign-download", "sign-upload":
		return r.Version == "" && r.IfMatch == "" && r.Range == nil && r.Headers == nil
	}
	if action == "list-versions" {
		return r == (Request{Prefix: r.Prefix, Cursor: r.Cursor, Limit: r.Limit}) &&
			ValidKey(r.Prefix, true) && r.Limit > 0 && r.Limit <= 1000 && len(r.Cursor) <= 16384
	}
	if !ValidKey(r.Key, false) {
		return false
	}
	want := Request{Key: r.Key}
	switch action {
	case "attrs":
	case "attrs-version", "delete-version", "get-version", "get-range":
		if action != "get-range" {
			if !ValidVersion(r.Version) {
				return false
			}
			want.Version = r.Version
		}
		if action == "get-range" || (action == "get-version" && r.Range != nil) {
			if r.Range == nil || !r.Range.Valid() {
				return false
			}
			want.Range = r.Range
		}
	case "delete-if-match", "replace-metadata-if-match", "put-if-match", "create-with-attrs", "put-with-attrs":
		if strings.HasSuffix(action, "-if-match") {
			if !ValidRevision(r.IfMatch) {
				return false
			}
			want.IfMatch = r.IfMatch
		}
		if action != "delete-if-match" {
			if r.Headers == nil || !r.Headers.Valid() {
				return false
			}
			want.Headers = r.Headers
			if action == "replace-metadata-if-match" {
				if r.Headers.ContentType != "" || r.Headers.CacheControl != "" || r.Headers.ContentDisposition != "" {
					return false
				}
			} else {
				if r.Headers.ContentType == "" {
					return false
				}
				want.Data = r.Data
				want.IfAbsent = action == "create-with-attrs"
			}
		}
	default:
		return false
	}
	return r == want
}

func (r ByteRange) Valid() bool {
	return r.Length > 0 && r.Length <= MaxObjectBytes && r.Offset >= 0 && r.Offset <= math.MaxInt64-r.Length && (!r.Suffix || r.Offset == 0)
}

func (r ByteRange) Header() string {
	if r.Suffix {
		return fmt.Sprintf("bytes=-%d", r.Length)
	}
	return fmt.Sprintf("bytes=%d-%d", r.Offset, r.Offset+r.Length-1)
}

func (r ByteRange) expectedLength(contentRange string) int64 {
	_, total, ok := strings.Cut(contentRange, "/")
	size, valid := Generation(total)
	if !ok || !valid || r.Offset >= size {
		return -1
	}
	start := r.Offset
	if r.Suffix {
		start = max(0, size-r.Length)
	}
	count := min(size-start, r.Length)
	if contentRange != fmt.Sprintf("bytes %d-%d/%d", start, start+count-1, size) {
		return -1
	}
	return count
}

func ReadObject(body io.Reader, status int, length int64, contentRange string, selection *ByteRange) (Response, error) {
	limit := int64(MaxObjectBytes)
	if selection != nil {
		limit = selection.expectedLength(contentRange)
		if status != http.StatusPartialContent || limit < 1 || (length >= 0 && length != limit) {
			return Response{}, ErrUnavailable
		}
	} else if status != http.StatusOK || contentRange != "" {
		return Response{}, ErrUnavailable
	} else if length > limit {
		return Response{}, ErrInvalid
	}
	data, err := io.ReadAll(io.LimitReader(body, limit+1))
	var tooLarge *http.MaxBytesError
	if selection == nil && (errors.As(err, &tooLarge) || int64(len(data)) > limit) {
		return Response{}, ErrInvalid
	}
	if err != nil || (length >= 0 && int64(len(data)) != length) || (selection != nil && int64(len(data)) != limit) {
		return Response{}, ErrUnavailable
	}
	return Response{Data: base64.StdEncoding.EncodeToString(data)}, nil
}
