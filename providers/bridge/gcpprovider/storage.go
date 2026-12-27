package gcpprovider

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"io"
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
	if action == "list" {
		return p.list(ctx, name, req)
	}
	if req.Key == "" || len(req.Key) > 1024 || req.Key == "." || req.Key == ".." || strings.ContainsAny(req.Key, "\r\n") {
		return contract.Response{}, contract.ErrInvalid
	}
	switch action {
	case "sign-download", "sign-upload":
		return p.signedURL(ctx, name, action, req)
	case "get":
		res, err := p.objects.Get(name, req.Key).Context(ctx).Download()
		if err != nil {
			return contract.Response{}, cloudError(err)
		}
		defer res.Body.Close()
		if res.ContentLength > maxObject {
			return contract.Response{}, contract.ErrInvalid
		}
		data, err := io.ReadAll(res.Body)
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			return contract.Response{}, contract.ErrInvalid
		}
		if err != nil || res.StatusCode != http.StatusOK {
			return contract.Response{}, contract.ErrUnavailable
		}
		return contract.Response{Data: base64.StdEncoding.EncodeToString(data)}, nil
	case "put":
		data, ok := decode(req.Data, maxObject)
		if !ok {
			return contract.Response{}, contract.ErrInvalid
		}
		call := p.objects.Insert(name, &storage.Object{Name: req.Key}).
			Media(bytes.NewReader(data), googleapi.ContentType("application/octet-stream"), googleapi.ChunkSize(0))
		if req.IfAbsent {
			call.IfGenerationMatch(0)
		}
		_, err := call.Fields("name").Context(ctx).Do()
		var apiErr *googleapi.Error
		if req.IfAbsent && errors.As(err, &apiErr) && apiErr.Code == http.StatusPreconditionFailed {
			return contract.Response{}, contract.ErrExists
		}
		return contract.Response{}, cloudError(err)
	case "delete":
		err := p.objects.Delete(name, req.Key).Context(ctx).Do()
		return contract.Response{}, cloudError(err)
	default:
		return contract.Response{}, contract.ErrInvalid
	}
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
		if obj == nil || obj.Name == "" || len(obj.Name) > 1024 || obj.Size > math.MaxInt64 {
			return contract.Response{}, contract.ErrUnavailable
		}
		items = append(items, contract.Object{Key: obj.Name, Size: int64(obj.Size)})
	}
	return contract.Response{Items: items, Cursor: page.NextPageToken}, nil
}
