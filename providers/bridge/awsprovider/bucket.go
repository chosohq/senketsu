package awsprovider

import (
	"bytes"
	"context"
	"encoding/base64"
	"net/url"
	"regexp"
	"strings"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/aws/middleware"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/aws/aws-sdk-go-v2/service/s3/types"
	smithyhttp "github.com/aws/smithy-go/transport/http"
	"github.com/chosohq/senketsu/providers/bridge/contract"
)

const (
	maxObjectBytes = contract.MaxObjectBytes
	maxKeyBytes    = 1024
	maxCursorBytes = 16 << 10
)

var bucketName = regexp.MustCompile(`^[a-z][a-z0-9-]{1,61}[a-z0-9]$`)

func (p *provider) bucket(ctx context.Context, name, action string, req contract.Request) (contract.Response, error) {
	if !bucketName.MatchString(name) || !req.ValidObjectOptions(action) {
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
	var version, match *string
	if req.Version != "" {
		version = &req.Version
	}
	if req.IfMatch != "" {
		tag, ok := strings.CutPrefix(req.IfMatch, "s3:")
		if !ok {
			return contract.Response{}, contract.ErrInvalid
		}
		match = aws.String(`"` + tag + `"`)
	}
	switch action {
	case "sign-download", "sign-upload":
		return p.signedURL(ctx, name, action, req)
	case "attrs", "attrs-version", "replace-metadata-if-match":
		return p.attributes(ctx, name, req, version, match)
	case "get", "get-range", "get-version":
		in := &s3.GetObjectInput{Bucket: &name, Key: &req.Key, VersionId: version}
		if req.Range != nil {
			in.Range = aws.String(req.Range.Header())
		}
		out, err := p.objects.GetObject(ctx, in)
		if err != nil {
			return contract.Response{}, serviceError(err)
		}
		defer out.Body.Close()
		raw, ok := middleware.GetRawResponse(out.ResultMetadata).(*smithyhttp.Response)
		if !ok || (version != nil && aws.ToString(out.VersionId) != *version) {
			return contract.Response{}, contract.ErrUnavailable
		}
		return contract.ReadObject(out.Body, raw.StatusCode, raw.ContentLength, aws.ToString(out.ContentRange), req.Range)
	case "put", "create-with-attrs", "put-with-attrs", "put-if-match":
		data, err := decode(req.Data, maxObjectBytes)
		if err != nil {
			return contract.Response{}, err
		}
		in := &s3.PutObjectInput{Bucket: &name, Key: &req.Key, Body: bytes.NewReader(data), IfMatch: match}
		if req.IfAbsent {
			in.IfNoneMatch = aws.String("*")
		}
		if h := req.Headers; h != nil {
			in.ContentType, in.Metadata = &h.ContentType, h.Metadata
			if h.CacheControl != "" {
				in.CacheControl = &h.CacheControl
			}
			if h.ContentDisposition != "" {
				in.ContentDisposition = &h.ContentDisposition
			}
		}
		out, err := p.objects.PutObject(ctx, in)
		if err != nil || action == "put" {
			return contract.Response{}, objectError(err, match != nil)
		}
		return written(out.ETag, out.VersionId)
	case "delete", "delete-version", "delete-if-match":
		_, err := p.objects.DeleteObject(ctx, &s3.DeleteObjectInput{Bucket: &name, Key: &req.Key, VersionId: version, IfMatch: match})
		return contract.Response{}, objectError(err, match != nil)
	}
	return contract.Response{}, contract.ErrInvalid
}

func (p *provider) signedURL(ctx context.Context, name, action string, req contract.Request) (contract.Response, error) {
	ttl, err := req.Lifetime()
	if err != nil {
		return contract.Response{}, err
	}
	client := s3.NewPresignClient(p.objects, s3.WithPresignExpires(ttl),
		s3.WithPresignClientFromClientOptions(func(o *s3.Options) {
			o.RequestChecksumCalculation = aws.RequestChecksumCalculationWhenRequired
		}))
	region := p.objects.Options().Region
	host := name + ".s3." + region + ".amazonaws.com"
	if len(region) > 3 && region[:3] == "cn-" {
		host += ".cn"
	}
	if action == "sign-download" {
		get, err := client.PresignGetObject(ctx, &s3.GetObjectInput{Bucket: &name, Key: &req.Key})
		if err != nil {
			return contract.Response{}, contract.ErrUnavailable
		}
		return contract.SignedURL(get.URL, host)
	}
	put, err := client.PresignPutObject(ctx, &s3.PutObjectInput{Bucket: &name, Key: &req.Key})
	if err != nil {
		return contract.Response{}, contract.ErrUnavailable
	}
	return contract.SignedURL(put.URL, host)
}

func (p *provider) list(ctx context.Context, name string, req contract.Request) (contract.Response, error) {
	if req.Limit < 0 || req.Limit > 1000 || len(req.Prefix) > maxKeyBytes || len(req.Cursor) > maxCursorBytes {
		return contract.Response{}, contract.ErrInvalid
	}
	if req.Limit == 0 {
		req.Limit = 100
	}
	in := &s3.ListObjectsV2Input{
		Bucket: &name, Prefix: &req.Prefix, MaxKeys: aws.Int32(int32(req.Limit)), EncodingType: types.EncodingTypeUrl,
	}
	if req.Cursor != "" {
		in.ContinuationToken = &req.Cursor
	}
	out, err := p.objects.ListObjectsV2(ctx, in)
	if err != nil {
		return contract.Response{}, serviceError(err)
	}
	cursor := aws.ToString(out.NextContinuationToken)
	if len(out.Contents) > req.Limit || len(cursor) > maxCursorBytes || (aws.ToBool(out.IsTruncated) && cursor == "") {
		return contract.Response{}, contract.ErrUnavailable
	}
	items := make([]contract.Object, 0, len(out.Contents))
	for _, item := range out.Contents {
		key := aws.ToString(item.Key)
		if out.EncodingType == types.EncodingTypeUrl {
			key, err = url.PathUnescape(key)
		}
		if err != nil || !contract.ValidKey(key, false) || !strings.HasPrefix(key, req.Prefix) || item.Size == nil || *item.Size < 0 {
			return contract.Response{}, contract.ErrUnavailable
		}
		items = append(items, contract.Object{Key: key, Size: *item.Size})
	}
	return contract.Response{Items: items, Cursor: cursor}, nil
}

func (p *provider) listVersions(ctx context.Context, name string, req contract.Request) (contract.Response, error) {
	in := &s3.ListObjectVersionsInput{Bucket: &name, Prefix: &req.Prefix, MaxKeys: aws.Int32(int32(req.Limit)), EncodingType: types.EncodingTypeUrl}
	if req.Cursor != "" {
		raw, err := base64.RawURLEncoding.Strict().DecodeString(req.Cursor)
		key, version, ok := strings.Cut(string(raw), "\x00")
		if err != nil || !ok || !contract.ValidKey(key, false) || !strings.HasPrefix(key, req.Prefix) ||
			(version != "" && !contract.ValidVersion(version)) {
			return contract.Response{}, contract.ErrInvalid
		}
		in.KeyMarker = &key
		if version != "" {
			in.VersionIdMarker = &version
		}
	}
	out, err := p.objects.ListObjectVersions(ctx, in)
	if err != nil {
		return contract.Response{}, serviceError(err)
	}
	count := len(out.Versions) + len(out.DeleteMarkers)
	if count > req.Limit {
		return contract.Response{}, contract.ErrUnavailable
	}
	decodeKey := func(raw *string) (string, bool) {
		key := aws.ToString(raw)
		var err error
		if out.EncodingType == types.EncodingTypeUrl {
			key, err = url.PathUnescape(key)
		}
		return key, err == nil && contract.ValidKey(key, false) && strings.HasPrefix(key, req.Prefix)
	}
	page := &contract.VersionPage{Items: make([]contract.Version, 0, count)}
	for _, obj := range out.Versions {
		key, ok := decodeKey(obj.Key)
		if !ok || !contract.ValidVersion(aws.ToString(obj.VersionId)) || obj.Size == nil || *obj.Size < 0 {
			return contract.Response{}, contract.ErrUnavailable
		}
		page.Items = append(page.Items, contract.Version{Key: key, Version: *obj.VersionId, Size: *obj.Size})
	}
	for _, marker := range out.DeleteMarkers {
		key, ok := decodeKey(marker.Key)
		if !ok || !contract.ValidVersion(aws.ToString(marker.VersionId)) {
			return contract.Response{}, contract.ErrUnavailable
		}
		page.Items = append(page.Items, contract.Version{Key: key, Version: *marker.VersionId, DeleteMarker: true})
	}
	if aws.ToBool(out.IsTruncated) {
		key, ok := decodeKey(out.NextKeyMarker)
		version := aws.ToString(out.NextVersionIdMarker)
		if !ok || (version != "" && !contract.ValidVersion(version)) {
			return contract.Response{}, contract.ErrUnavailable
		}
		page.Cursor = base64.RawURLEncoding.EncodeToString([]byte(key + "\x00" + version))
		if page.Cursor == req.Cursor {
			return contract.Response{}, contract.ErrUnavailable
		}
	}
	return contract.Response{History: page}, nil
}
