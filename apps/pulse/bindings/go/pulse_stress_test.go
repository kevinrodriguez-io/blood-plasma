package pulse

import (
	"fmt"
	"math"
	"runtime"
	"sync"
	"sync/atomic"
	"testing"
)

func TestPulseBoard16ThreadStress(t *testing.T) {
	runtime.GOMAXPROCS(16)
	if err := VerifyABI(); err != nil {
		t.Fatalf("VerifyABI failed: %v", err)
	}

	board, err := NewPulseBoard("Go16ThreadStress")
	if err != nil {
		t.Fatalf("NewPulseBoard failed: %v", err)
	}
	defer board.Close()

	const waves = 2
	const numWorkers = 16
	const itersPerWorker = 25
	var claimedCount atomic.Int64
	var completedCount atomic.Int64
	var errCount atomic.Int64

	for wave := 0; wave < waves; wave++ {
		start := make(chan struct{})
		var wg sync.WaitGroup
		wg.Add(numWorkers)
		for tid := 0; tid < numWorkers; tid++ {
			go func(w, id int) {
				defer wg.Done()
				<-start
				samples := []MetricSample{
					{TsMs: int64(id), LatencyUs: 40.0, Load: 1.0},
					{TsMs: int64(id + 1), LatencyUs: 80.0, Load: 3.0},
				}
				for i := 0; i < itersPerWorker; i++ {
					title := fmt.Sprintf("go-w%d-t%d-i%d", w, id, i)
					item, err := board.AddTask(title, uint32((i%10)+1), uint32(((id+i)%10)+1))
					if err != nil || item.Id == 0 {
						errCount.Add(1)
						t.Errorf("AddTask failed: item=%+v err=%v", item, err)
						return
					}
					if i%5 == 0 {
						if snap, err := board.Snapshot(); err != nil || snap.Revision < 2 {
							errCount.Add(1)
							t.Errorf("Snapshot failed: %+v err=%v", snap, err)
							return
						}
					}
					if tc, err := board.TryTaskCount(); err != nil || tc == 0 {
						errCount.Add(1)
						t.Errorf("TryTaskCount failed: tc=%d err=%v", tc, err)
						return
					}
					if avg, err := TrySummarizeSamples(samples); err != nil || math.Abs(avg-70.0) > 1e-9 {
						errCount.Add(1)
						t.Errorf("TrySummarizeSamples failed: avg=%v err=%v", avg, err)
						return
					}
					if i%4 == 0 {
						claimed, err := board.ClaimNext(fmt.Sprintf("go-worker-%d", id))
						if err != nil {
							errCount.Add(1)
							t.Errorf("ClaimNext failed: %v", err)
							return
						}
						if claimed != nil {
							claimedCount.Add(1)
							if _, err := board.CompleteTask(claimed.Id, 42.5); err != nil {
								errCount.Add(1)
								t.Errorf("CompleteTask failed: %v", err)
								return
							}
							completedCount.Add(1)
						}
					}
				}
			}(wave, tid)
		}
		close(start)
		wg.Wait()
	}

	if errCount.Load() != 0 {
		t.Fatalf("encountered %d worker errors", errCount.Load())
	}
	wantTasks := uint64(waves * numWorkers * itersPerWorker)
	if got := board.TaskCount(); got != wantTasks {
		t.Fatalf("TaskCount = %d, want %d", got, wantTasks)
	}
	snap, err := board.Snapshot()
	if err != nil {
		t.Fatalf("final Snapshot failed: %v", err)
	}
	if uint64(len(snap.Tasks)) != wantTasks {
		t.Fatalf("snapshot tasks len = %d, want %d", len(snap.Tasks), wantTasks)
	}
	seen := make(map[uint64]bool, wantTasks)
	for _, task := range snap.Tasks {
		if seen[task.Id] {
			t.Fatalf("duplicate task id %d", task.Id)
		}
		seen[task.Id] = true
	}
	if claimedCount.Load() == 0 || claimedCount.Load() != completedCount.Load() {
		t.Fatalf("claimed=%d completed=%d mismatch", claimedCount.Load(), completedCount.Load())
	}
	if trap := LastTrap(); trap != nil {
		t.Fatalf("unexpected trailing trap: %v", trap)
	}
}
