package main

import (
	"crypto/rand"
	"crypto/sha256"
	"errors"
	"fmt"
	"os"

	"github.com/chosohq/senketsu/providers/bridge/contract"
)

func objectName(key string) string {
	return fmt.Sprintf("%x", sha256.Sum256([]byte(key)))
}

func (f *fixture) create(req contract.Request) error {
	if !req.IfAbsent {
		return contract.ErrInvalid
	}
	if f.directory == nil {
		if _, ok := f.objects[req.Key]; ok {
			return contract.ErrExists
		}
		f.objects[req.Key] = req.Data
		return nil
	}
	tmp := ".pending-" + rand.Text()
	file, err := f.directory.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return contract.ErrUnavailable
	}
	defer f.directory.Remove(tmp)
	_, err = file.WriteString(req.Data)
	if file.Close() != nil || err != nil {
		return contract.ErrUnavailable
	}
	err = f.directory.Link(tmp, objectName(req.Key))
	if errors.Is(err, os.ErrExist) {
		return contract.ErrExists
	}
	if err != nil {
		return contract.ErrUnavailable
	}
	return nil
}

func (f *fixture) get(key string) (string, error) {
	if f.directory == nil {
		value, ok := f.objects[key]
		if !ok {
			return "", contract.ErrNotFound
		}
		return value, nil
	}
	data, err := f.directory.ReadFile(objectName(key))
	if errors.Is(err, os.ErrNotExist) {
		return "", contract.ErrNotFound
	}
	if err != nil {
		return "", contract.ErrUnavailable
	}
	return string(data), nil
}
