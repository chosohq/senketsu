package gcpprovider

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	gcs "cloud.google.com/go/storage"
	"github.com/chosohq/senketsu/providers/bridge/contract"
	"google.golang.org/api/googleapi"
	"google.golang.org/api/iamcredentials/v1"
	"google.golang.org/api/storage/v1"
)

func (p *provider) bucket(ctx context.Context, name, action string, req contract.Request) (contract.Response, error) {
	if !req.ValidObjectOptions(action) {
		return contract.Response{}, contract.ErrInvalid
	}
	if action == "list" {
		return p.list(ctx, name, req)
	}
	if action == "list-versions" {
		return p.listVersions(ctx, name, req)
	}
	if !contract.ValidKey(req.Key, false) {
		return contract.Response{}, contract.ErrInvalid
	}
	var generation, match int64
	if req.Version != "" {
		n, ok := contract.Generation(req.Version)
		if !ok {
			return contract.Response{}, contract.ErrInvalid
		}
		generation = n
	}
	if req.IfMatch != "" {
		n, ok := contract.Generation(strings.TrimPrefix(req.IfMatch, "gcs:"))
		if !ok {
			return contract.Response{}, contract.ErrInvalid
		}
		match = n
	}
	switch action {
	case "sign-download", "sign-upload":
		return p.signedURL(ctx, name, action, req)
	case "attrs", "attrs-version", "replace-metadata-if-match":
		return p.attributes(ctx, name, req, generation, match)
	case "get", "get-range", "get-version":
		call := p.objects.Get(name, req.Key).Context(ctx)
		if generation != 0 {
			call.Generation(generation)
		}
		if req.Range != nil {
			call.Header().Set("Range", req.Range.Header())
		}
		res, err := call.Download()
		if err != nil {
			return contract.Response{}, cloudError(err)
		}
		defer res.Body.Close()
		if generation != 0 && res.Header.Get("X-Goog-Generation") != req.Version {
			return contract.Response{}, contract.ErrUnavailable
		}
		return contract.ReadObject(res.Body, res.StatusCode, res.ContentLength, res.Header.Get("Content-Range"), req.Range)
	case "put", "create-with-attrs", "put-with-attrs", "put-if-match":
		data, ok := decode(req.Data, maxObject)
		if !ok {
			return contract.Response{}, contract.ErrInvalid
		}
		obj := &storage.Object{Name: req.Key}
		contentType := "application/octet-stream"
		if h := req.Headers; h != nil {
			contentType = h.ContentType
			obj.ContentType, obj.CacheControl, obj.Metadata = contentType, h.CacheControl, h.Metadata
			obj.ContentDisposition = h.ContentDisposition
		}
		call := p.objects.Insert(name, obj).
			Media(bytes.NewReader(data), googleapi.ContentType(contentType), googleapi.ChunkSize(0))
		if req.IfAbsent {
			call.IfGenerationMatch(0)
		} else if match != 0 {
			call.IfGenerationMatch(match)
		}
		out, err := call.Fields("name", "generation").Context(ctx).Do()
		if err != nil || action == "put" {
			return contract.Response{}, objectError(err, match != 0, req.IfAbsent)
		}
		return written(out, req.Key)
	case "delete", "delete-version", "delete-if-match":
		call := p.objects.Delete(name, req.Key)
		if generation != 0 {
			call.Generation(generation)
		}
		if match != 0 {
			call.IfGenerationMatch(match)
		}
		return contract.Response{}, objectError(call.Context(ctx).Do(), match != 0, false)
	default:
		return contract.Response{}, contract.ErrInvalid
	}
}

func objectError(err error, conditional, create bool) error {
	var apiErr *googleapi.Error
	if errors.As(err, &apiErr) {
		if conditional && (apiErr.Code == http.StatusPreconditionFailed || apiErr.Code == http.StatusNotFound) {
			return contract.ErrPrecondition
		}
		if create && apiErr.Code == http.StatusPreconditionFailed {
			return contract.ErrExists
		}
	}
	return cloudError(err)
}

func written(obj *storage.Object, key string) (contract.Response, error) {
	if obj == nil || obj.Generation <= 0 || obj.Name != key {
		return contract.Response{}, contract.ErrUnavailable
	}
	version := strconv.FormatInt(obj.Generation, 10)
	return contract.Response{Written: &contract.Revision{Version: version, Revision: "gcs:" + version}}, nil
}

func (p *provider) attributes(ctx context.Context, name string, req contract.Request, generation, match int64) (contract.Response, error) {
	call := p.objects.Get(name, req.Key).Fields("name", "generation", "metageneration", "size", "updated", "contentType", "cacheControl", "contentDisposition", "metadata")
	if generation != 0 {
		call.Generation(generation)
	}
	if match != 0 {
		call.IfGenerationMatch(match)
	}
	obj, err := call.Context(ctx).Do()
	if err != nil {
		return contract.Response{}, objectError(err, match != 0, false)
	}
	rev, err := written(obj, req.Key)
	if err != nil || (generation != 0 && obj.Generation != generation) || obj.Size > math.MaxInt64 {
		return contract.Response{}, contract.ErrUnavailable
	}
	h := contract.ObjectHeaders{ContentType: obj.ContentType, CacheControl: obj.CacheControl, ContentDisposition: obj.ContentDisposition, Metadata: obj.Metadata}
	if h.Metadata == nil {
		h.Metadata = map[string]string{}
	}
	if !h.Valid() {
		return contract.Response{}, contract.ErrUnavailable
	}
	if match == 0 {
		updated, err := time.Parse(time.RFC3339Nano, obj.Updated)
		if err != nil || updated.Unix() < 0 {
			return contract.Response{}, contract.ErrUnavailable
		}
		return contract.Response{Attrs: &contract.ObjectAttrs{
			Key: req.Key, Size: int64(obj.Size), Modified: updated.Unix(), Revision: *rev.Written, ObjectHeaders: h,
		}}, nil
	}
	if obj.Generation != match {
		return contract.Response{}, contract.ErrPrecondition
	}
	if obj.Metageneration <= 0 {
		return contract.Response{}, contract.ErrUnavailable
	}
	change := req.AttributePatch()
	patch := &storage.Object{Metadata: change.Metadata}
	if change.Metadata != nil {
		patch.ForceSendFields = []string{"Metadata"}
		for key := range obj.Metadata {
			if _, keep := patch.Metadata[key]; !keep {
				patch.NullFields = append(patch.NullFields, "Metadata."+key)
			}
		}
	}
	if change.ContentType != nil {
		patch.ContentType = *change.ContentType
		if patch.ContentType == "" {
			patch.ContentType = "application/octet-stream"
		}
	}
	if change.CacheControl != nil {
		patch.CacheControl = *change.CacheControl
		if patch.CacheControl == "" {
			patch.NullFields = append(patch.NullFields, "CacheControl")
		}
	}
	if change.ContentDisposition != nil {
		patch.ContentDisposition = *change.ContentDisposition
		if patch.ContentDisposition == "" {
			patch.NullFields = append(patch.NullFields, "ContentDisposition")
		}
	}
	out, err := p.objects.Patch(name, req.Key, patch).IfGenerationMatch(match).IfMetagenerationMatch(obj.Metageneration).
		Fields("name", "generation").Context(ctx).Do()
	if err != nil {
		return contract.Response{}, objectError(err, true, false)
	}
	if out == nil || out.Generation != match {
		return contract.Response{}, contract.ErrUnavailable
	}
	return written(out, req.Key)
}

func (p *provider) signedURL(ctx context.Context, name, action string, req contract.Request) (contract.Response, error) {
	if p.signer == nil {
		return contract.Response{}, contract.ErrForbidden
	}
	ttl, err := req.Lifetime()
	if err != nil {
		return contract.Response{}, err
	}
	method := http.MethodGet
	if action == "sign-upload" {
		method = http.MethodPut
	}
	signed, err := gcs.SignedURL(name, req.Key, &gcs.SignedURLOptions{
		GoogleAccessID: p.signerEmail,
		Method:         method,
		Expires:        time.Now().Add(ttl + time.Second/2),
		Scheme:         gcs.SigningSchemeV4,
		Hostname:       "storage.googleapis.com",
		SignBytes: func(payload []byte) ([]byte, error) {
			res, err := p.signer.SignBlob("projects/-/serviceAccounts/"+p.signerEmail, &iamcredentials.SignBlobRequest{
				Payload: base64.StdEncoding.EncodeToString(payload),
			}).Context(ctx).Do()
			if err != nil {
				return nil, cloudError(err)
			}
			sig, ok := decode(res.SignedBlob, 1024)
			if !ok || len(sig) == 0 {
				return nil, contract.ErrUnavailable
			}
			return sig, nil
		},
	})
	if err != nil {
		return contract.Response{}, contract.ErrUnavailable
	}
	u, err := url.Parse(signed)
	if err != nil || u.Query().Get("X-Goog-Expires") != strconv.Itoa(req.TTL) {
		return contract.Response{}, contract.ErrUnavailable
	}
	return contract.SignedURL(signed, "storage.googleapis.com")
}

func (p *provider) list(ctx context.Context, name string, req contract.Request) (contract.Response, error) {
	if req.Limit < 0 || req.Limit > 1000 || len(req.Prefix) > 1024 || len(req.Cursor) > maxToken {
		return contract.Response{}, contract.ErrInvalid
	}
	if req.Limit == 0 {
		req.Limit = 100
	}
	call := p.objects.List(name).Prefix(req.Prefix).MaxResults(int64(req.Limit))
	if req.Cursor != "" {
		call.PageToken(req.Cursor)
	}
	page, err := call.Fields("items(name,size)", "nextPageToken").Context(ctx).Do()
	if err != nil {
		return contract.Response{}, cloudError(err)
	}
	if page == nil || len(page.Items) > req.Limit || len(page.NextPageToken) > maxToken {
		return contract.Response{}, contract.ErrUnavailable
	}
	items := make([]contract.Object, 0, len(page.Items))
	for _, obj := range page.Items {
		if obj == nil || !contract.ValidKey(obj.Name, false) || !strings.HasPrefix(obj.Name, req.Prefix) || obj.Size > math.MaxInt64 {
			return contract.Response{}, contract.ErrUnavailable
		}
		items = append(items, contract.Object{Key: obj.Name, Size: int64(obj.Size)})
	}
	return contract.Response{Items: items, Cursor: page.NextPageToken}, nil
}

func (p *provider) listVersions(ctx context.Context, name string, req contract.Request) (contract.Response, error) {
	call := p.objects.List(name).Versions(true).Prefix(req.Prefix).MaxResults(int64(req.Limit))
	if req.Cursor != "" {
		call.PageToken(req.Cursor)
	}
	page, err := call.Fields("items(name,size,generation)", "nextPageToken").Context(ctx).Do()
	if err != nil {
		return contract.Response{}, cloudError(err)
	}
	if page == nil || len(page.Items) > req.Limit || len(page.NextPageToken) > maxToken ||
		(req.Cursor != "" && req.Cursor == page.NextPageToken) {
		return contract.Response{}, contract.ErrUnavailable
	}
	history := &contract.VersionPage{Items: make([]contract.Version, 0, len(page.Items)), Cursor: page.NextPageToken}
	for _, obj := range page.Items {
		if obj == nil || !contract.ValidKey(obj.Name, false) || !strings.HasPrefix(obj.Name, req.Prefix) ||
			obj.Size > math.MaxInt64 || obj.Generation <= 0 {
			return contract.Response{}, contract.ErrUnavailable
		}
		history.Items = append(history.Items, contract.Version{Key: obj.Name, Size: int64(obj.Size), Version: strconv.FormatInt(obj.Generation, 10)})
	}
	return contract.Response{History: history}, nil
}
