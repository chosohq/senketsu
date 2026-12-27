package proxy

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"unicode/utf8"
)

type operation struct{ kind, name, action string }

type permission uint8

const (
	denied permission = iota
	allowed
	createOnly
)

type Scope struct {
	bindings Bindings
	grants   map[operation]permission
}

type actionMap map[string]map[string][]string

func FromEnvironment() (Scope, error) {
	bindings, err := Load(os.Getenv("SENKETSU_BINDINGS"))
	if err != nil {
		return Scope{}, err
	}
	role, haveRole := os.LookupEnv("SENKETSU_PROVIDER_ROLE")
	path, havePath := os.LookupEnv("SENKETSU_GRANTS")
	if !haveRole && !havePath {
		return Scope{bindings: bindings}, nil
	}
	if path == "" || (role != "api" && role != "worker") {
		return Scope{}, errors.New("set both SENKETSU_PROVIDER_ROLE (api or worker) and SENKETSU_GRANTS")
	}
	return bindings.Restrict(path, role)
}

func (b Bindings) Restrict(path, role string) (Scope, error) {
	var roles map[string]actionMap
	if err := readDocument(path, "grants", &roles); err != nil {
		return Scope{}, err
	}
	if len(roles[role]) == 0 {
		return Scope{}, errors.New("no grants for provider role")
	}
	for _, names := range b {
		targets := make(map[string]bool)
		for _, target := range names {
			if targets[target] {
				return Scope{}, errors.New("ambiguous provider binding")
			}
			targets[target] = true
		}
	}
	var selected map[operation]permission
	for id, groups := range roles {
		if (id != "api" && id != "worker") || len(groups) == 0 {
			return Scope{}, errors.New("invalid grants role")
		}
		grants, err := groups.compile()
		if err != nil {
			return Scope{}, err
		}
		if id == role {
			selected = grants
		}
	}
	for op := range selected {
		if b.target(op) == "" {
			return Scope{}, errors.New("missing binding for provider grant")
		}
	}
	return Scope{bindings: b, grants: selected}, nil
}

func (groups actionMap) compile() (map[operation]permission, error) {
	grants := make(map[operation]permission)
	for kind, names := range groups {
		if actions[kind] == nil || len(names) == 0 {
			return nil, errors.New("invalid grants group")
		}
		for name, list := range names {
			if !validName(kind, name) || len(list) == 0 {
				return nil, errors.New("invalid grants resource")
			}
			for _, action := range list {
				op := operation{kind, name, action}
				mode := allowed
				if kind == "bucket" && action == "create" {
					op.action, mode = "put", createOnly
				}
				if !op.supported() || grants[op] != denied {
					return nil, errors.New("invalid or duplicate grant")
				}
				grants[op] = mode
			}
		}
	}
	return grants, nil
}

func (op operation) supported() bool {
	return actions[op.kind][op.action] || (op.kind == "bucket" && bucketScopes[op.action])
}

func (b Bindings) target(op operation) string {
	target := b[op.kind][op.name]
	if !op.supported() || (bucketScopes[op.action] && b[op.action][op.name] != target) {
		return ""
	}
	return target
}

func (s Scope) resolve(op operation) (string, permission) {
	target := s.bindings.target(op)
	if target == "" {
		return "", denied
	}
	if s.grants == nil {
		return target, allowed
	}
	return target, s.grants[op]
}

func readDocument(path, label string, out any) error {
	file, err := os.Open(path)
	if err != nil {
		return fmt.Errorf("cannot read provider %s", label)
	}
	defer file.Close()
	const limit = 1 << 20
	raw, err := io.ReadAll(io.LimitReader(file, limit+1))
	if err != nil || len(raw) > limit || !utf8.Valid(raw) || json.Unmarshal(raw, out) != nil ||
		!uniqueKeys(json.NewDecoder(bytes.NewReader(raw))) {
		return fmt.Errorf("invalid %s document", label)
	}
	return nil
}

func uniqueKeys(d *json.Decoder) bool {
	token, err := d.Token()
	if err != nil {
		return false
	}
	if token != json.Delim('{') && token != json.Delim('[') {
		return true
	}
	keys := make(map[json.Token]bool)
	for d.More() {
		if token == json.Delim('{') {
			key, err := d.Token()
			if err != nil || keys[key] {
				return false
			}
			keys[key] = true
		}
		if !uniqueKeys(d) {
			return false
		}
	}
	_, err = d.Token()
	return err == nil
}
