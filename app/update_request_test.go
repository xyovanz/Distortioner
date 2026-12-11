package main

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestQueueUpdateRequestIsAnEmptyExclusiveMarker(t *testing.T) {
	dir := t.TempDir()
	if err := queueUpdateRequest(dir); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "requested")
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Size() != 0 || info.Mode().Perm() != 0o600 {
		t.Fatalf("unexpected marker size or permissions: %v", info)
	}
	if err := queueUpdateRequest(dir); !errors.Is(err, os.ErrExist) {
		t.Fatalf("expected a duplicate request error, got %v", err)
	}
}

func TestQueueUpdateRequestDoesNotFollowExistingSymlink(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(dir, "target")
	if err := os.Symlink(target, filepath.Join(dir, "requested")); err != nil {
		t.Fatal(err)
	}
	if err := queueUpdateRequest(dir); !errors.Is(err, os.ErrExist) {
		t.Fatalf("expected rejection, got %v", err)
	}
	if _, err := os.Stat(target); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("target should not exist, got %v", err)
	}
}
