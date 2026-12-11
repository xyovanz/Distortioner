package main

import (
	"testing"
	"time"

	tb "gopkg.in/telebot.v3"
)

// Recover middleware swallows panics; Done must still run or lifecycle.wait hangs forever on shutdown.
func TestApplyShutdownMiddleware_DoneOnPanic(t *testing.T) {
	d := DistorterBot{lifecycle: &shutdownGate{}}
	h := d.ApplyShutdownMiddleware(func(c tb.Context) error {
		panic("simulated handler panic")
	})

	func() {
		defer func() { _ = recover() }()
		_ = h(nil)
	}()

	done := make(chan struct{})
	go func() {
		d.lifecycle.wait()
		close(done)
	}()

	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("lifecycle.wait blocked after panic; Done was skipped")
	}
}

func TestApplyShutdownMiddleware_DoneOnSuccess(t *testing.T) {
	d := DistorterBot{lifecycle: &shutdownGate{}}
	h := d.ApplyShutdownMiddleware(func(c tb.Context) error {
		return nil
	})
	if err := h(nil); err != nil {
		t.Fatal(err)
	}

	done := make(chan struct{})
	go func() {
		d.lifecycle.wait()
		close(done)
	}()

	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("lifecycle.wait blocked after success")
	}
}

func TestShutdownRejectsNewHandler(t *testing.T) {
	d := DistorterBot{lifecycle: &shutdownGate{}}
	d.lifecycle.stop()
	h := d.ApplyShutdownMiddleware(func(c tb.Context) error {
		t.Fatal("handler was admitted after shutdown")
		return nil
	})
	if err := h(nil); err != nil {
		t.Fatal(err)
	}
}
