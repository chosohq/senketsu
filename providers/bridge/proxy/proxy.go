package proxy

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

const Address = "127.0.0.1:9410"

var (
	resource    = regexp.MustCompile(`^[a-z]([a-z0-9.-]{0,61}[a-z0-9])?$`)
	secret      = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]{0,62}$`)
	objectField = regexp.MustCompile(`^[a-z][a-z0-9_-]{0,62}$`)
	actions     = map[string]map[string]bool{
		"bucket":       {"get": true, "put": true, "delete": true, "list": true},
		"topic":        {"publish": true},
		"subscription": {"pull": true, "ack": true, "retry": true},
		"secret":       {"get": true},
	}
	bucketScopes = map[string]bool{
		"sign-download": true, "sign-upload": true,
		"attrs": true, "attrs-version": true, "get-range": true, "get-version": true,
		"list-versions": true, "delete-version": true,
		"create-with-attrs": true, "put-with-attrs": true, "put-if-match": true,
		"delete-if-match": true, "replace-metadata-if-match": true,
	}
)

type Bindings map[string]map[string]string

func validName(kind, name string) bool {
	if kind == "secret" {
		return secret.MatchString(name)
	}
	if i := strings.LastIndexByte(name, '.'); kind == "subscription" && i >= 0 {
		return resource.MatchString(name[:i]) && resource.MatchString(name[i+1:])
	}
	return resource.MatchString(name) && (kind == "topic" || !strings.Contains(name, "."))
}

func Load(path string) (Bindings, error) {
	var document map[string]json.RawMessage
	if err := readDocument(path, "bindings", &document); err != nil {
		return nil, err
	}
	out := make(Bindings)
	total := 0
	for kind, value := range document {
		if kind == "database" || kind == "cache" || kind == "dead_letter" {
			continue
		}
		var names map[string]string
		if (actions[kind] == nil && !bucketScopes[kind]) || json.Unmarshal(value, &names) != nil || names == nil {
			return nil, errors.New("invalid bindings group")
		}
		for name, target := range names {
			if !validName(kind, name) || len(target) == 0 || len(target) > 2048 ||
				strings.IndexFunc(target, unicode.IsSpace) != -1 || strings.IndexFunc(target, unicode.IsControl) != -1 {
				return nil, fmt.Errorf("invalid %s binding", kind)
			}
			total++
		}
		out[kind] = names
	}
	for scope := range bucketScopes {
		for name, target := range out[scope] {
			if out["bucket"][name] != target {
				return nil, errors.New("object operations require the same bucket binding")
			}
		}
	}
	queues := make(map[string]bool)
	for name, target := range out["subscription"] {
		i := strings.LastIndexByte(name, '.')
		if queues[target] || (i >= 0 && out["subscription"][name[i+1:]] != "") {
			return nil, errors.New("ambiguous subscription binding")
		}
		queues[target] = true
	}
	if total == 0 {
		return nil, errors.New("no cloud bindings")
	}
	return out, nil
}

type Handler struct {
	scope    Scope
	provider contract.Provider
	slots    chan struct{}
}

func New(bindings Bindings, provider contract.Provider) *Handler {
	return Scope{bindings: bindings}.Handler(provider)
}

func (s Scope) Handler(provider contract.Provider) *Handler {
	return &Handler{scope: s, provider: provider, slots: make(chan struct{}, 16)}
}

func validInput(kind, action string, req *contract.Request) bool {
	if action == "sign-download" || action == "sign-upload" {
		_, err := req.Lifetime()
		return err == nil && contract.ValidKey(req.Key, false) && *req == (contract.Request{Key: req.Key, TTL: req.TTL})
	}
	if req.TTL != 0 {
		return false
	}
	if len(req.Token) > 16384 || len(req.Cursor) > 16384 || req.Limit < 0 || req.Limit > 1000 {
		return false
	}
	if kind == "bucket" && bucketScopes[action] {
		if !req.ValidObjectOptions(action) {
			return false
		}
	} else if req.Version != "" || req.IfMatch != "" || req.Range != nil || req.Headers != nil || req.Patch != nil {
		return false
	} else if kind == "bucket" {
		if action == "list" {
			if !contract.ValidKey(req.Prefix, true) {
				return false
			}
		} else if !contract.ValidKey(req.Key, false) {
			return false
		}
	}
	if kind == "subscription" && action != "pull" && req.Token == "" {
		return false
	}
	switch action {
	case "put", "publish", "put-with-attrs", "create-with-attrs", "put-if-match":
		maxBytes := contract.MaxObjectBytes
		if action == "publish" {
			maxBytes = 256 << 10
		}
		if len(req.Data) > base64.StdEncoding.EncodedLen(maxBytes) || strings.ContainsAny(req.Data, "\r\n") {
			return false
		}
		n, err := io.Copy(io.Discard, base64.NewDecoder(base64.StdEncoding.Strict(), strings.NewReader(req.Data)))
		return err == nil && n <= int64(maxBytes) && (action != "publish" || n != 0)
	default:
		return req.Data == ""
	}
}

func status(err error) int {
	switch {
	case errors.Is(err, contract.ErrNotFound):
		return http.StatusNotFound
	case errors.Is(err, contract.ErrExists):
		return http.StatusConflict
	case errors.Is(err, contract.ErrPrecondition):
		return http.StatusPreconditionFailed
	case errors.Is(err, contract.ErrInvalid):
		return http.StatusBadRequest
	case errors.Is(err, contract.ErrForbidden):
		return http.StatusForbidden
	default:
		return http.StatusServiceUnavailable
	}
}

func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	if r.Host != Address || r.Header.Get("Origin") != "" {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	if r.Method == http.MethodGet && r.RequestURI == "/healthz" {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if r.Method != http.MethodPost || r.Header.Get("X-Senketsu-Provider") != "1" {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	parts := strings.Split(r.RequestURI, "/")
	if len(parts) != 5 || parts[0] != "" || parts[1] != "v1" {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	kind, name, action := parts[2], parts[3], parts[4]
	target, permission := h.scope.resolve(operation{kind, name, action})
	if permission == denied {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	select {
	case h.slots <- struct{}{}:
		defer func() { <-h.slots }()
	default:
		w.WriteHeader(http.StatusServiceUnavailable)
		return
	}
	var input *contract.Request
	limit := int64(128 << 10)
	switch action {
	case "put", "put-with-attrs", "create-with-attrs", "put-if-match":
		limit = 6 << 20
	case "publish":
		limit = 352 << 10
	}
	var body io.Reader = http.MaxBytesReader(w, r.Body, limit)
	if kind == "bucket" {
		raw, err := io.ReadAll(body)
		if err != nil || !utf8.Valid(raw) || !validBucketJSON(json.NewDecoder(bytes.NewReader(raw)), action, 0) {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		body = bytes.NewReader(raw)
	}
	decoder := json.NewDecoder(body)
	decoder.DisallowUnknownFields()
	if decoder.Decode(&input) != nil || input == nil || decoder.Decode(new(any)) != io.EOF || !validInput(kind, action, input) {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	if permission == createOnly && !input.IfAbsent {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	if input.Patch != nil && input.Patch.ChangesHeaders() {
		if other, grant := h.scope.resolve(operation{kind, name, "put-if-match"}); other != target || grant != allowed {
			w.WriteHeader(http.StatusForbidden)
			return
		}
	}
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	response, err := h.provider.Do(ctx, kind, target, action, *input)
	if err != nil {
		w.WriteHeader(status(err))
		return
	}
	if response.Items == nil {
		response.Items = []contract.Object{}
	}
	_ = json.NewEncoder(w).Encode(response)
}

func bucketFieldAllowed(action, field string) bool {
	switch field {
	case "version":
		return action == "get-version" || action == "attrs-version" || action == "delete-version"
	case "if_match":
		return strings.HasSuffix(action, "-if-match")
	case "range":
		return action == "get-range" || action == "get-version"
	case "headers":
		return action == "create-with-attrs" || action == "put-with-attrs" || action == "put-if-match" || action == "replace-metadata-if-match"
	case "patch":
		return action == "replace-metadata-if-match"
	}
	return true
}

func validBucketJSON(d *json.Decoder, action string, depth int) bool {
	if depth > 2 {
		return false
	}
	if depth == 0 {
		if token, err := d.Token(); err != nil || token != json.Delim('{') {
			return false
		}
	}
	seen := make(map[string]bool)
	for d.More() {
		key, err := d.Token()
		name, ok := key.(string)
		if err != nil || !ok || len(seen) >= 32 || seen[name] || (depth < 2 && !objectField.MatchString(name)) ||
			(depth == 2 && !contract.ValidMetadataKey(name)) ||
			(depth == 0 && !bucketFieldAllowed(action, name)) {
			return false
		}
		seen[name] = true
		value, err := d.Token()
		if err != nil || value == nil || value == json.Delim('[') {
			return false
		}
		if value == json.Delim('{') && !validBucketJSON(d, action, depth+1) {
			return false
		}
	}
	if depth == 0 && (action == "put-with-attrs" || action == "create-with-attrs" || action == "put-if-match") && !seen["data"] {
		return false
	}
	end, err := d.Token()
	return err == nil && end == json.Delim('}')
}
