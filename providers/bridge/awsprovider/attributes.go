package awsprovider

import (
	"context"
	"net/url"
	"strings"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/aws/aws-sdk-go-v2/service/s3/types"
	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func objectError(err error, conditional bool) error {
	mapped := serviceError(err)
	if conditional && (mapped == contract.ErrNotFound || mapped == contract.ErrExists) {
		return contract.ErrPrecondition
	}
	return mapped
}

func written(tag, version *string) (contract.Response, error) {
	etag := aws.ToString(tag)
	if len(etag) < 3 || etag[0] != '"' || etag[len(etag)-1] != '"' {
		return contract.Response{}, contract.ErrUnavailable
	}
	rev := &contract.Revision{Revision: "s3:" + etag[1:len(etag)-1], Version: aws.ToString(version)}
	if !contract.ValidRevision(rev.Revision) || (rev.Version != "" && !contract.ValidVersion(rev.Version)) {
		return contract.Response{}, contract.ErrUnavailable
	}
	return contract.Response{Written: rev}, nil
}

func (p *provider) attributes(ctx context.Context, name string, req contract.Request, version, match *string) (contract.Response, error) {
	head, err := p.objects.HeadObject(ctx, &s3.HeadObjectInput{Bucket: &name, Key: &req.Key, VersionId: version, IfMatch: match})
	if err != nil {
		return contract.Response{}, objectError(err, match != nil)
	}
	rev, err := written(head.ETag, head.VersionId)
	if err != nil || (version != nil && rev.Written.Version != *version) || head.ContentLength == nil ||
		*head.ContentLength < 0 || head.LastModified == nil || head.LastModified.Unix() < 0 || aws.ToInt32(head.MissingMeta) != 0 {
		return contract.Response{}, contract.ErrUnavailable
	}
	h := contract.ObjectHeaders{
		ContentType: aws.ToString(head.ContentType), CacheControl: aws.ToString(head.CacheControl),
		ContentDisposition: aws.ToString(head.ContentDisposition), Metadata: head.Metadata,
	}
	if h.Metadata == nil {
		h.Metadata = map[string]string{}
	}
	if !h.Valid() {
		return contract.Response{}, contract.ErrUnavailable
	}
	if match == nil {
		return contract.Response{Attrs: &contract.ObjectAttrs{
			Key: req.Key, Size: *head.ContentLength, Modified: head.LastModified.Unix(), Revision: *rev.Written, ObjectHeaders: h,
		}}, nil
	}
	if rev.Written.Revision != req.IfMatch {
		return contract.Response{}, contract.ErrPrecondition
	}
	if *head.ContentLength > maxObjectBytes || strings.Contains(req.IfMatch, "-") ||
		(head.ServerSideEncryption != "" && head.ServerSideEncryption != types.ServerSideEncryptionAes256) ||
		head.ObjectLockMode != "" || head.ObjectLockLegalHoldStatus == types.ObjectLockLegalHoldStatusOn {
		return contract.Response{}, contract.ErrInvalid
	}
	source := strings.ReplaceAll((&url.URL{Path: name + "/" + req.Key}).EscapedPath(), "+", "%2B")
	patch := req.AttributePatch()
	if patch.Metadata != nil {
		h.Metadata = patch.Metadata
	}
	field := func(old, next *string, fallback string) *string {
		if next == nil {
			return old
		}
		if *next != "" {
			return next
		}
		if fallback != "" {
			return &fallback
		}
		return nil
	}
	out, err := p.objects.CopyObject(ctx, &s3.CopyObjectInput{
		Bucket: &name, Key: &req.Key, CopySource: &source, CopySourceIfMatch: match, IfMatch: match,
		MetadataDirective: types.MetadataDirectiveReplace, Metadata: h.Metadata,
		ContentType:        field(head.ContentType, patch.ContentType, "application/octet-stream"),
		CacheControl:       field(head.CacheControl, patch.CacheControl, ""),
		ContentDisposition: field(head.ContentDisposition, patch.ContentDisposition, ""),
		ContentEncoding:    head.ContentEncoding, ContentLanguage: head.ContentLanguage, Expires: head.Expires,
		StorageClass: head.StorageClass, WebsiteRedirectLocation: head.WebsiteRedirectLocation,
		ServerSideEncryption: head.ServerSideEncryption,
	})
	if err != nil {
		return contract.Response{}, objectError(err, true)
	}
	if out.CopyObjectResult == nil || aws.ToString(out.CopyObjectResult.ETag) != *match {
		return contract.Response{}, contract.ErrUnavailable
	}
	return written(out.CopyObjectResult.ETag, out.VersionId)
}
