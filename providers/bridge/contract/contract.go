package contract

import (
	"context"
	"encoding/base64"
	"errors"
	"strings"
	"time"
)

var (
	ErrNotFound     = errors.New("not found")
	ErrExists       = errors.New("already exists")
	ErrPrecondition = errors.New("precondition failed")
	ErrInvalid      = errors.New("invalid request")
	ErrForbidden    = errors.New("forbidden")
	ErrUnavailable  = errors.New("provider unavailable")
)

type Request struct {
	Key      string         `json:"key"`
	Data     string         `json:"data"`
	Token    string         `json:"token"`
	Prefix   string         `json:"prefix"`
	Cursor   string         `json:"cursor"`
	Limit    int            `json:"limit"`
	IfAbsent bool           `json:"if_absent"`
	TTL      int            `json:"ttl_seconds"`
	Version  string         `json:"version,omitempty"`
	IfMatch  string         `json:"if_match,omitempty"`
	Range    *ByteRange     `json:"range,omitempty"`
	Headers  *ObjectHeaders `json:"headers,omitempty"`
	Patch    *ObjectPatch   `json:"patch,omitempty"`
}

func (r Request) Lifetime() (time.Duration, error) {
	if r.TTL < 1 || r.TTL > 7*24*60*60 {
		return 0, ErrInvalid
	}
	return time.Duration(r.TTL) * time.Second, nil
}

func SignedURL(url, expectedHost string) (Response, error) {
	if !strings.HasPrefix(url, "https://"+expectedHost+"/") || len(url) > 16384 {
		return Response{}, ErrUnavailable
	}
	return Response{Data: base64.StdEncoding.EncodeToString([]byte(url))}, nil
}

type Object struct {
	Key  string `json:"key"`
	Size int64  `json:"size"`
}

type Response struct {
	Data    string       `json:"data"`
	ID      string       `json:"id"`
	Token   string       `json:"token"`
	Cursor  string       `json:"cursor"`
	Items   []Object     `json:"items"`
	Attrs   *ObjectAttrs `json:"attrs,omitempty"`
	Written *Revision    `json:"written,omitempty"`
	History *VersionPage `json:"history,omitempty"`
}

type Provider interface {
	Do(ctx context.Context, kind, physicalName, action string, request Request) (Response, error)
}
