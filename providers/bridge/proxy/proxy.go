package proxy

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"regexp"
	"strings"
	"time"
	"unicode"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

const Address = "127.0.0.1:9410"

var (
	resource = regexp.MustCompile(`^[a-z]([a-z0-9.-]{0,61}[a-z0-9])?$`)
	secret   = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]{0,62}$`)
	actions  = map[string]map[string]bool{
		"bucket":       {"get": true, "put": true, "delete": true, "list": true, "sign-download": true, "sign-upload": true},
		"topic":        {"publish": true},
		"subscription": {"pull": true, "ack": true, "retry": true},
		"secret":       {"get": true},
	}
)

type Bindings map[string]map[string]string

func validName(kind, name string) bool {
	if kind == "secret" {
		return secret.MatchString(name)
	}
	return resource.MatchString(name) && (kind == "topic" || !strings.Contains(name, "."))
}

func Load(path string) (Bindings, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, errors.New("cannot read provider bindings")
	}
	var document map[string]json.RawMessage
	if len(raw) > 1<<20 || json.Unmarshal(raw, &document) != nil {
		return nil, errors.New("invalid bindings document")
	}
	out := make(Bindings)
	total := 0
	for kind, value := range document {
		if kind == "database" || kind == "cache" || kind == "dead_letter" {
			continue
		}
		var names map[string]string
		if (actions[kind] == nil && kind != "sign-download" && kind != "sign-upload") || json.Unmarshal(value, &names) != nil || names == nil {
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
	for _, scope := range []string{"sign-download", "sign-upload"} {
		for name, target := range out[scope] {
			if out["bucket"][name] != target {
				return nil, errors.New("signed objects require the same bucket binding")
			}
		}
	}
	if total == 0 {
		return nil, errors.New("no cloud bindings")
	}
	return out, nil
}

type Handler struct {
	bindings Bindings
	provider contract.Provider
	slots    chan struct{}
}

func New(bindings Bindings, provider contract.Provider) *Handler {
	return &Handler{bindings: bindings, provider: provider, slots: make(chan struct{}, 16)}
}

func validKey(s string, prefix bool) bool {
	if len(s) > 1024 || strings.Contains(s, `\`) || strings.HasPrefix(s, "/") || strings.IndexFunc(s, unicode.IsControl) >= 0 {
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

func validInput(kind, action string, req *contract.Request) bool {
	if action == "sign-download" || action == "sign-upload" {
		_, err := req.Lifetime()
		return err == nil && validKey(req.Key, false) && *req == (contract.Request{Key: req.Key, TTL: req.TTL})
	}
	if req.TTL != 0 {
		return false
	}
	if len(req.Token) > 16384 || len(req.Cursor) > 16384 || req.Limit < 0 || req.Limit > 1000 {
		return false
	}
	if kind == "bucket" {
		if action == "list" {
			if !validKey(req.Prefix, true) {
				return false
			}
		} else if !validKey(req.Key, false) {
			return false
		}
	}
	if kind == "subscription" && action != "pull" && req.Token == "" {
		return false
	}
	switch action {
	case "put", "publish":
		maxBytes := 4 << 20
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
	target := h.bindings[kind][name]
	if target == "" || !actions[kind][action] ||
		((action == "sign-download" || action == "sign-upload") && h.bindings[action][name] != target) {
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
	case "put":
		limit = 6 << 20
	case "publish":
		limit = 352 << 10
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&input) != nil || input == nil || decoder.Decode(new(any)) != io.EOF || !validInput(kind, action, input) {
		w.WriteHeader(http.StatusBadRequest)
		return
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
