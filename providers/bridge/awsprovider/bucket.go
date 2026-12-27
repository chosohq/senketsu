package awsprovider

import (
	"bytes"
	"context"
	"encoding/base64"
	"io"
	"net/url"
	"regexp"
	"unicode/utf8"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/aws/aws-sdk-go-v2/service/s3/types"
	"github.com/chosohq/senketsu/providers/bridge/contract"
)

const (
	maxObjectBytes = 4 << 20
	maxKeyBytes    = 1024
	maxCursorBytes = 16 << 10
)

var bucketName = regexp.MustCompile(`^[a-z][a-z0-9-]{1,61}[a-z0-9]$`)

func (p *provider) bucket(ctx context.Context, name, action string, req contract.Request) (contract.Response, error) {
	if !bucketName.MatchString(name) {
		return contract.Response{}, contract.ErrInvalid
	}
	if action == "list" {
		return p.list(ctx, name, req)
	}
	if req.Key == "" || len(req.Key) > maxKeyBytes {
		return contract.Response{}, contract.ErrInvalid
	}
	switch action {
	case "sign-download", "sign-upload":
		return p.signedURL(ctx, name, action, req)
	case "get":
		out, err := p.objects.GetObject(ctx, &s3.GetObjectInput{Bucket: &name, Key: &req.Key})
		if err != nil {
			return contract.Response{}, serviceError(err)
		}
		defer out.Body.Close()
		if aws.ToInt64(out.ContentLength) > maxObjectBytes {
			return contract.Response{}, contract.ErrInvalid
		}
		data, err := io.ReadAll(io.LimitReader(out.Body, maxObjectBytes+1))
		if err != nil {
			return contract.Response{}, contract.ErrUnavailable
		}
		if len(data) > maxObjectBytes {
			return contract.Response{}, contract.ErrInvalid
		}
		return contract.Response{Data: base64.StdEncoding.EncodeToString(data)}, nil
	case "put":
		data, err := decode(req.Data, maxObjectBytes)
		if err != nil {
			return contract.Response{}, err
		}
		in := &s3.PutObjectInput{Bucket: &name, Key: &req.Key, Body: bytes.NewReader(data)}
		if req.IfAbsent {
			in.IfNoneMatch = aws.String("*")
		}
		_, err = p.objects.PutObject(ctx, in)
		return contract.Response{}, serviceError(err)
	case "delete":
		_, err := p.objects.DeleteObject(ctx, &s3.DeleteObjectInput{Bucket: &name, Key: &req.Key})
		return contract.Response{}, serviceError(err)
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
		if err != nil || key == "" || len(key) > maxKeyBytes || !utf8.ValidString(key) || item.Size == nil || *item.Size < 0 {
			return contract.Response{}, contract.ErrUnavailable
		}
		items = append(items, contract.Object{Key: key, Size: *item.Size})
	}
	return contract.Response{Items: items, Cursor: cursor}, nil
}
