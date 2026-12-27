package contract

import (
	"context"
	"errors"
)

var (
	ErrNotFound    = errors.New("not found")
	ErrExists      = errors.New("already exists")
	ErrInvalid     = errors.New("invalid request")
	ErrForbidden   = errors.New("forbidden")
	ErrUnavailable = errors.New("provider unavailable")
)

type Request struct {
	Key      string `json:"key"`
	Data     string `json:"data"`
	Token    string `json:"token"`
	Prefix   string `json:"prefix"`
	Cursor   string `json:"cursor"`
	Limit    int    `json:"limit"`
	IfAbsent bool   `json:"if_absent"`
}

type Object struct {
	Key  string `json:"key"`
	Size int64  `json:"size"`
}

type Response struct {
	Data   string   `json:"data"`
	ID     string   `json:"id"`
	Token  string   `json:"token"`
	Cursor string   `json:"cursor"`
	Items  []Object `json:"items"`
}

type Provider interface {
	Do(ctx context.Context, kind, physicalName, action string, request Request) (Response, error)
}
