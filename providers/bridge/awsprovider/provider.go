package awsprovider

import (
	"context"
	"encoding/base64"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/aws/aws-sdk-go-v2/service/secretsmanager"
	"github.com/aws/aws-sdk-go-v2/service/sns"
	"github.com/aws/aws-sdk-go-v2/service/sqs"
	"github.com/aws/smithy-go"
	"github.com/aws/smithy-go/logging"
	"github.com/chosohq/senketsu/providers/bridge/contract"
)

type provider struct {
	objects *s3.Client
	topics  *sns.Client
	queues  *sqs.Client
	secrets *secretsmanager.Client
}

func New(ctx context.Context) (contract.Provider, error) {
	return load(ctx, http.DefaultTransport)
}

func load(ctx context.Context, transport http.RoundTripper) (contract.Provider, error) {
	client := awsClient{&http.Client{
		Transport: transport,
		Timeout:   30 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}}
	cfg, err := config.LoadDefaultConfig(ctx,
		config.WithHTTPClient(client),
		config.WithLogger(logging.Nop{}),
		config.WithRetryMaxAttempts(1),
	)
	if err != nil || cfg.Region == "" {
		return nil, contract.ErrUnavailable
	}
	return &provider{
		objects: s3.NewFromConfig(cfg, func(o *s3.Options) { o.BaseEndpoint = nil }),
		topics:  sns.NewFromConfig(cfg, func(o *sns.Options) { o.BaseEndpoint = nil }),
		queues:  sqs.NewFromConfig(cfg, func(o *sqs.Options) { o.BaseEndpoint = nil }),
		secrets: secretsmanager.NewFromConfig(cfg, func(o *secretsmanager.Options) { o.BaseEndpoint = nil }),
	}, nil
}

type awsClient struct{ client *http.Client }

func (c awsClient) Do(req *http.Request) (*http.Response, error) {
	host := req.URL.Host
	switch host {
	case "169.254.169.254", "169.254.170.2", "169.254.170.23", "[fd00:ec2::254]", "[fd00:ec2::23]":
	default:
		if req.URL.Scheme != "https" || !(strings.HasSuffix(host, ".amazonaws.com") ||
			strings.HasSuffix(host, ".amazonaws.com.cn") || strings.HasSuffix(host, ".api.aws") ||
			strings.HasSuffix(host, ".api.amazonwebservices.com.cn")) {
			return nil, contract.ErrForbidden
		}
	}
	resp, err := c.client.Do(req)
	if err != nil {
		return nil, err
	}
	resp.Body = http.MaxBytesReader(nil, resp.Body, maxObjectBytes+1)
	return resp, nil
}

func (p *provider) Do(ctx context.Context, kind, name, action string, req contract.Request) (contract.Response, error) {
	if name == "" {
		return contract.Response{}, contract.ErrInvalid
	}
	switch kind {
	case "bucket":
		return p.bucket(ctx, name, action, req)
	case "topic":
		if action == "publish" {
			return p.publish(ctx, name, req.Data)
		}
	case "subscription":
		return p.subscription(ctx, name, action, req.Token)
	case "secret":
		if action == "get" {
			return p.secret(ctx, name)
		}
	}
	return contract.Response{}, contract.ErrInvalid
}

func (p *provider) secret(ctx context.Context, name string) (contract.Response, error) {
	out, err := p.secrets.GetSecretValue(ctx, &secretsmanager.GetSecretValueInput{SecretId: &name})
	if err != nil {
		return contract.Response{}, serviceError(err)
	}
	if (out.SecretString == nil) == (out.SecretBinary == nil) {
		return contract.Response{}, contract.ErrUnavailable
	}
	data := out.SecretBinary
	if out.SecretString != nil {
		data = []byte(*out.SecretString)
	}
	if len(data) > 64<<10 {
		return contract.Response{}, contract.ErrUnavailable
	}
	return contract.Response{Data: base64.StdEncoding.EncodeToString(data)}, nil
}

func decode(data string, limit int) ([]byte, error) {
	if len(data) > base64.StdEncoding.EncodedLen(limit) || strings.ContainsAny(data, "\r\n") {
		return nil, contract.ErrInvalid
	}
	raw, err := base64.StdEncoding.Strict().DecodeString(data)
	if err != nil || len(raw) > limit {
		return nil, contract.ErrInvalid
	}
	return raw, nil
}

func serviceError(err error) error {
	if err == nil {
		return nil
	}
	var api smithy.APIError
	if errors.As(err, &api) {
		switch api.ErrorCode() {
		case "NoSuchKey", "NoSuchBucket", "NoSuchVersion", "NotFound", "ResourceNotFoundException",
			"QueueDoesNotExist", "AWS.SimpleQueueService.NonExistentQueue":
			return contract.ErrNotFound
		case "PreconditionFailed":
			return contract.ErrExists
		case "AccessDenied", "AccessDeniedException", "AuthorizationError", "InvalidAccessKeyId",
			"InvalidSecurity", "KMSAccessDenied", "KMSAccessDeniedException", "KmsAccessDenied":
			return contract.ErrForbidden
		case "InvalidRange", "InvalidArgument", "InvalidRequest", "InvalidParameter", "InvalidParameterValue",
			"InvalidParameterException", "ReceiptHandleIsInvalid", "MessageNotInflight":
			return contract.ErrInvalid
		}
	}
	var status interface{ HTTPStatusCode() int }
	if errors.As(err, &status) {
		switch status.HTTPStatusCode() {
		case http.StatusUnauthorized, http.StatusForbidden:
			return contract.ErrForbidden
		case http.StatusNotFound:
			return contract.ErrNotFound
		case http.StatusPreconditionFailed:
			return contract.ErrExists
		case http.StatusRequestedRangeNotSatisfiable:
			return contract.ErrInvalid
		}
	}
	return contract.ErrUnavailable
}
