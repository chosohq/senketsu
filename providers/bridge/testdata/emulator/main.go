package main

import (
	"context"
	"encoding/base64"
	"net/http"
	"os"
	"sync"
	"time"

	"github.com/chosohq/senketsu/providers/bridge/contract"
	"github.com/chosohq/senketsu/providers/bridge/proxy"
)

type fixture struct {
	mu      sync.Mutex
	secret  string
	pending string
	token   string
	objects map[string]string
}

func (f *fixture) Do(_ context.Context, kind, target, action string, req contract.Request) (contract.Response, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if target != "fixture-"+kind {
		return contract.Response{}, contract.ErrForbidden
	}
	var response contract.Response
	switch kind + "/" + action {
	case "secret/get":
		response.Data = f.secret
	case "bucket/put":
		if !req.IfAbsent {
			return response, contract.ErrInvalid
		}
		if _, ok := f.objects[req.Key]; ok {
			return response, contract.ErrExists
		}
		f.objects[req.Key] = req.Data
	case "bucket/get":
		value, ok := f.objects[req.Key]
		if !ok {
			return response, contract.ErrNotFound
		}
		response.Data = value
	case "topic/publish":
		if f.pending != "" {
			return response, contract.ErrUnavailable
		}
		f.pending = req.Data
		f.token = "first"
		response.ID = "event"
	case "subscription/pull":
		if f.pending == "" {
			return response, contract.ErrNotFound
		}
		response.ID, response.Token, response.Data = "event", f.token, f.pending
	case "subscription/ack":
		if req.Token != f.token || f.pending == "" {
			return response, contract.ErrInvalid
		}
		if f.token == "first" {
			f.token = "redelivery"
		} else {
			f.pending = ""
			println("redelivery acknowledged")
		}
	default:
		return response, contract.ErrInvalid
	}
	return response, nil
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "health" {
		resp, err := http.Get("http://" + proxy.Address + "/healthz")
		if err != nil || resp.StatusCode != http.StatusNoContent {
			os.Exit(1)
		}
		return
	}
	bindings, err := proxy.Load(os.Getenv("SENKETSU_BINDINGS"))
	if err != nil {
		os.Exit(1)
	}
	key, err := os.ReadFile("/fixture/key")
	if err != nil || len(key) == 0 {
		os.Exit(1)
	}
	driver := &fixture{objects: make(map[string]string), secret: base64.StdEncoding.EncodeToString(key)}
	server := http.Server{Addr: proxy.Address, Handler: proxy.New(bindings, driver), ReadHeaderTimeout: 3 * time.Second}
	if server.ListenAndServe() != nil {
		os.Exit(1)
	}
}
