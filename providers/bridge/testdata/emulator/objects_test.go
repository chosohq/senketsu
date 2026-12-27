package main

import (
	"encoding/base64"
	"os"
	"strings"
	"testing"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func TestSharedCreate(t *testing.T) {
	dir := t.TempDir()
	open := func() *fixture {
		root, err := os.OpenRoot(dir)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { root.Close() })
		return &fixture{directory: root}
	}
	key := "nested/" + strings.Repeat("x", 512)
	reader := open()
	if _, err := reader.get(key); err != contract.ErrNotFound {
		t.Fatal("unexpected initial object")
	}
	results := make(chan error, 2)
	for _, content := range []string{"a", "b"} {
		writer := open()
		req := contract.Request{Key: key, Data: base64.StdEncoding.EncodeToString([]byte(content)), IfAbsent: true}
		go func() { results <- writer.create(req) }()
	}
	first, second := <-results, <-results
	if !((first == nil && second == contract.ErrExists) || (second == nil && first == contract.ErrExists)) {
		t.Fatal("expected only one successful create")
	}
	data, err := reader.get(key)
	if err != nil || (data != "YQ==" && data != "Yg==") {
		t.Fatal("missing or incomplete object")
	}
	if files, err := os.ReadDir(dir); err != nil || len(files) != 1 {
		t.Fatal("leaked temporary object")
	}
}
