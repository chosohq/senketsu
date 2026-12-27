package main

import (
	"context"
	"encoding/base64"
	"net/http"
	"os"
	"strconv"
	"sync"
	"time"

	"github.com/chosohq/senketsu/providers/bridge/contract"
	"github.com/chosohq/senketsu/providers/bridge/proxy"
)

type fixture struct {
	mu        sync.Mutex
	secret    string
	queue     []event
	inflight  map[string]event
	objects   map[string]string
	directory *os.Root
	published int
	leases    int
	failFirst bool
}

type event struct {
	id, data  string
	delivered bool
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
		if f.secret == "" {
			return response, contract.ErrForbidden
		}
		response.Data = f.secret
	case "bucket/put":
		return response, f.create(req)
	case "bucket/get":
		value, err := f.get(req.Key)
		return contract.Response{Data: value}, err
	case "topic/publish":
		if f.failFirst {
			f.failFirst = false
			println("rejected first publish")
			return response, contract.ErrUnavailable
		}
		f.published++
		response.ID = strconv.Itoa(f.published)
		f.queue = append(f.queue, event{id: response.ID, data: req.Data})
	case "subscription/pull":
		if len(f.queue) == 0 {
			return response, contract.ErrNotFound
		}
		msg := f.queue[0]
		f.queue = f.queue[1:]
		f.leases++
		response.ID, response.Token, response.Data = msg.id, strconv.Itoa(f.leases), msg.data
		f.inflight[response.Token] = msg
	case "subscription/ack", "subscription/retry":
		msg, found := f.inflight[req.Token]
		if !found {
			return response, contract.ErrInvalid
		}
		delete(f.inflight, req.Token)
		if action == "retry" || !msg.delivered {
			msg.delivered = true
			f.queue = append(f.queue, msg)
		} else {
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
	scope, err := proxy.FromEnvironment()
	if err != nil {
		os.Exit(1)
	}
	driver := &fixture{
		objects: make(map[string]string), inflight: make(map[string]event),
		failFirst: os.Getenv("FIXTURE_FAIL_FIRST") == "1",
	}
	if os.Getenv("SENKETSU_PROVIDER_ROLE") != "worker" {
		key, err := os.ReadFile("/fixture/key")
		if err != nil || len(key) == 0 {
			os.Exit(1)
		}
		driver.secret = base64.StdEncoding.EncodeToString(key)
	}
	if dir, enabled := os.LookupEnv("FIXTURE_OBJECTS"); enabled {
		driver.directory, err = os.OpenRoot(dir)
		if err != nil {
			os.Exit(1)
		}
		defer driver.directory.Close()
	}
	server := http.Server{Addr: proxy.Address, Handler: scope.Handler(driver), ReadHeaderTimeout: 3 * time.Second}
	if server.ListenAndServe() != nil {
		os.Exit(1)
	}
}
