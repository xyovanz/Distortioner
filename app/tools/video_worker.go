package tools

import (
	"errors"
	"github.com/graynk/distortioner/queue"
	"sync"
)

var ErrWorkerStopped = errors.New("video worker is shutting down")

type VideoWorker struct {
	mu          sync.Mutex
	stopped     bool
	done        chan struct{}
	running     sync.WaitGroup
	queue       *queue.HonestJobQueue // the queue itself. separate from the channel, since we can't sort stuff in channels
	messenger   chan interface{}      // if there's something in the channel - there's something in the queue.
	workerCount int
}

func NewVideoWorker(workerCount int, priorityChats []int64) *VideoWorker {
	// Heap backing store hint; grows as needed up to MaxQueueLen.
	initialCap := 300
	// Must fit every successfully Push'd job: Push allows Len() == MaxQueueLen+1.
	messengerCap := queue.MaxQueueLen + 1
	worker := VideoWorker{
		queue:       queue.NewHonestJobQueue(initialCap, priorityChats),
		messenger:   make(chan interface{}, messengerCap),
		workerCount: workerCount,
		done:        make(chan struct{}),
	}
	worker.running.Add(workerCount)
	for i := 0; i < workerCount; i++ {
		go func() { defer worker.running.Done(); worker.run() }()
	}
	go func() { worker.running.Wait(); close(worker.done) }()
	return &worker
}

func (vw *VideoWorker) BanUser(userID int64) {
	vw.queue.BanUser(userID)
}

func (vw *VideoWorker) run() {
	for range vw.messenger {
		job := vw.queue.Pop()
		if job != nil {
			job.Run()
		}
	}
}

func (vw *VideoWorker) Submit(userID int64, runnable func()) (int, error) {
	vw.mu.Lock()
	defer vw.mu.Unlock()
	if vw.stopped {
		return 0, ErrWorkerStopped
	}
	pos, err := vw.queue.Push(userID, runnable)
	if err != nil {
		return 0, err
	}
	// Pending wakes are enough if bans left stale notifications in a full channel.
	select {
	case vw.messenger <- nil:
	default:
	}
	return pos, nil
}

func (vw *VideoWorker) Shutdown() <-chan struct{} {
	vw.mu.Lock()
	defer vw.mu.Unlock()
	if !vw.stopped {
		vw.stopped = true
		close(vw.messenger)
	}
	return vw.done
}

func (vw *VideoWorker) QueueStats() (int, int) {
	return vw.queue.Stats()
}

func (vw *VideoWorker) IsBusy() bool {
	return vw.queue.Len() > vw.workerCount
}

func (vw *VideoWorker) ToggleMaintenance() bool {
	return vw.queue.ToggleMaintenance()
}

func (vw *VideoWorker) Maintenance() bool {
	return vw.queue.Maintenance()
}
