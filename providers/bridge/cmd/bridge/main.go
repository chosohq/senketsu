package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/chosohq/senketsu/providers/bridge/awsprovider"
	"github.com/chosohq/senketsu/providers/bridge/contract"
	"github.com/chosohq/senketsu/providers/bridge/gcpprovider"
	"github.com/chosohq/senketsu/providers/bridge/proxy"
)

func run() error {
	if len(os.Args) == 2 && os.Args[1] == "health" {
		client := http.Client{Timeout: 2 * time.Second}
		response, err := client.Get("http://" + proxy.Address + "/healthz")
		if err != nil {
			return errors.New("provider not ready")
		}
		defer response.Body.Close()
		if response.StatusCode != http.StatusNoContent {
			return errors.New("unexpected provider response")
		}
		return nil
	}
	if len(os.Args) != 1 {
		return errors.New("usage: provider [health]")
	}
	bindings, err := proxy.Load(os.Getenv("SENKETSU_BINDINGS"))
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	var provider contract.Provider
	switch os.Getenv("SENKETSU_TARGET") {
	case "aws":
		provider, err = awsprovider.New(ctx)
	case "gcp":
		provider, err = gcpprovider.New(ctx)
	default:
		return errors.New("provider target must be aws or gcp")
	}
	if err != nil {
		return errors.New("provider initialization failed")
	}
	listener, err := net.Listen("tcp4", proxy.Address)
	if err != nil {
		return errors.New("provider loopback listener unavailable")
	}
	server := &http.Server{
		Handler:           proxy.New(bindings, provider),
		ReadHeaderTimeout: 3 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      20 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    16 << 10,
		ErrorLog:          log.New(io.Discard, "", 0),
	}
	done := make(chan error, 1)
	go func() { done <- server.Serve(listener) }()
	select {
	case <-ctx.Done():
		drain, cancel := context.WithTimeout(context.Background(), 12*time.Second)
		defer cancel()
		return server.Shutdown(drain)
	case err := <-done:
		return err
	}
}

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
