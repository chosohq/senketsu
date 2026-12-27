package gcpprovider

import (
	"context"
	"encoding/base64"
	"errors"
	"hash/crc32"
	"log/slog"
	"net/http"
	"os"
	"regexp"
	"strings"

	"cloud.google.com/go/auth/credentials"
	"cloud.google.com/go/auth/httptransport"
	"github.com/chosohq/senketsu/providers/bridge/contract"
	"google.golang.org/api/googleapi"
	"google.golang.org/api/iamcredentials/v1"
	"google.golang.org/api/option"
	"google.golang.org/api/pubsub/v1"
	"google.golang.org/api/secretmanager/v1"
	"google.golang.org/api/storage/v1"
)

const (
	universe   = "googleapis.com"
	maxObject  = contract.MaxObjectBytes
	maxMessage = 256 << 10
	maxSecret  = 64 << 10
	maxToken   = 16 << 10
)

var (
	bucketName   = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$`)
	resourceName = regexp.MustCompile(`^projects/[a-z0-9-]{1,30}/(topics|subscriptions|secrets)/[a-zA-Z0-9_-]{1,255}$`)
	silent       = slog.New(slog.DiscardHandler)
)

type provider struct {
	objects     *storage.ObjectsService
	broker      *pubsub.ProjectsService
	secrets     *secretmanager.ProjectsSecretsVersionsService
	signer      *iamcredentials.ProjectsServiceAccountsService
	signerEmail string
}

func New(ctx context.Context) (contract.Provider, error) {
	client, err := httptransport.NewClient(&httptransport.Options{
		DetectOpts: &credentials.DetectOptions{
			Scopes:         []string{storage.CloudPlatformScope},
			UniverseDomain: universe,
			Logger:         silent,
		},
		UniverseDomain:   universe,
		DisableTelemetry: true,
		Logger:           silent,
	})
	if err != nil {
		return nil, contract.ErrUnavailable
	}
	return newProvider(ctx, client.Transport)
}

type boundedTransport struct{ http.RoundTripper }

func (t boundedTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.URL.Query().Get("alt") == "media" {
		r = r.Clone(r.Context())
		r.Header.Set("Accept-Encoding", "gzip")
	}
	res, err := t.RoundTripper.RoundTrip(r)
	if err == nil {
		res.Body = http.MaxBytesReader(nil, res.Body, maxObject)
	}
	return res, err
}

func newProvider(ctx context.Context, transport http.RoundTripper) (contract.Provider, error) {
	client := &http.Client{
		Transport: boundedTransport{transport},
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	opts := []option.ClientOption{
		option.WithHTTPClient(client),
		option.WithUniverseDomain(universe),
		option.WithLogger(silent),
	}
	gcs, err := storage.NewService(ctx, opts...)
	if err != nil {
		return nil, contract.ErrUnavailable
	}
	ps, err := pubsub.NewService(ctx, opts...)
	if err != nil {
		return nil, contract.ErrUnavailable
	}
	sm, err := secretmanager.NewService(ctx, opts...)
	if err != nil {
		return nil, contract.ErrUnavailable
	}
	p := &provider{objects: gcs.Objects, broker: ps.Projects, secrets: sm.Projects.Secrets.Versions}
	if email := os.Getenv("SENKETSU_GCS_SIGNER"); email != "" {
		if !regexp.MustCompile(`^[a-z][a-z0-9-]{4,28}[a-z0-9]@[a-z][a-z0-9-]{4,28}[a-z0-9]\.iam\.gserviceaccount\.com$`).MatchString(email) {
			return nil, contract.ErrInvalid
		}
		iam, err := iamcredentials.NewService(ctx, opts...)
		if err != nil {
			return nil, contract.ErrUnavailable
		}
		p.signer, p.signerEmail = iam.Projects.ServiceAccounts, email
	}
	return p, nil
}

func (p *provider) Do(ctx context.Context, kind, name, action string, req contract.Request) (contract.Response, error) {
	if kind == "bucket" && bucketName.MatchString(name) {
		return p.bucket(ctx, name, action, req)
	}
	match := resourceName.FindStringSubmatch(name)
	if match == nil || match[1] != kind+"s" {
		return contract.Response{}, contract.ErrInvalid
	}
	switch {
	case kind == "topic" && action == "publish":
		return p.publish(ctx, name, req.Data)
	case kind == "subscription":
		return p.subscription(ctx, name, action, req.Token)
	case kind == "secret" && action == "get":
		return p.secret(ctx, name)
	default:
		return contract.Response{}, contract.ErrInvalid
	}
}

func (p *provider) secret(ctx context.Context, name string) (contract.Response, error) {
	version, err := p.secrets.Access(name + "/versions/latest").Context(ctx).Do()
	if err != nil {
		return contract.Response{}, cloudError(err)
	}
	if version == nil || version.Payload == nil {
		return contract.Response{}, contract.ErrUnavailable
	}
	payload := version.Payload
	data, ok := decode(payload.Data, maxSecret)
	if !ok {
		return contract.Response{}, contract.ErrUnavailable
	}
	if want := payload.DataCrc32c; want != 0 && want != int64(crc32.Checksum(data, crc32.MakeTable(crc32.Castagnoli))) {
		return contract.Response{}, contract.ErrUnavailable
	}
	return contract.Response{Data: payload.Data}, nil
}

func decode(s string, max int) ([]byte, bool) {
	if len(s) > base64.StdEncoding.EncodedLen(max) || strings.ContainsAny(s, "\r\n") {
		return nil, false
	}
	b, err := base64.StdEncoding.Strict().DecodeString(s)
	return b, err == nil && len(b) <= max
}

func cloudError(err error) error {
	if err == nil {
		return nil
	}
	var apiErr *googleapi.Error
	if errors.As(err, &apiErr) {
		switch apiErr.Code {
		case http.StatusBadRequest, http.StatusRequestEntityTooLarge, http.StatusRequestedRangeNotSatisfiable:
			return contract.ErrInvalid
		case http.StatusUnauthorized, http.StatusForbidden:
			return contract.ErrForbidden
		case http.StatusNotFound:
			return contract.ErrNotFound
		}
	}
	return contract.ErrUnavailable
}
