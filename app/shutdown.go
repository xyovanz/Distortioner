package main

import (
	tb "gopkg.in/telebot.v3"
	"sync"
)

// Serialize admission with stop so Wait cannot race a new handler's Add.
type shutdownGate struct {
	mu      sync.Mutex
	stopped bool
	wg      sync.WaitGroup
}

func (g *shutdownGate) begin() bool {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.stopped {
		return false
	}
	g.wg.Add(1)
	return true
}

func (g *shutdownGate) stop() {
	g.mu.Lock()
	g.stopped = true
	g.mu.Unlock()
}

func (g *shutdownGate) done() { g.wg.Done() }
func (g *shutdownGate) wait() { g.wg.Wait() }

// Pause intake without closing telebot's outgoing API client.
type managedPoller struct {
	tb.Poller
	started     chan struct{}
	closeIntake chan struct{}
}

func (p *managedPoller) Poll(b *tb.Bot, dest chan tb.Update, stop chan struct{}) {
	shutdown := make(chan struct{})
	done := make(chan struct{})
	defer close(done)
	go func() {
		select {
		case <-p.closeIntake:
		case <-stop:
		case <-done:
			return
		}
		close(shutdown)
	}()
	close(p.started)
	p.Poller.Poll(b, dest, shutdown)
}
