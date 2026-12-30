package plasma_bench

import (
	"fmt"
	"sort"
	"testing"
	"time"
)

var (
	benchSinkI64 int64
	benchSinkF64 float64
	benchSinkStr string
	benchSinkInt int
)

func runGoBench(name string, iters int, fn func()) {
	warm := iters / 4
	if warm < 1 {
		warm = 1
	}
	for i := 0; i < warm; i++ {
		fn()
	}
	samples := make([]float64, 9)
	for s := 0; s < 9; s++ {
		t0 := time.Now()
		for i := 0; i < iters; i++ {
			fn()
		}
		samples[s] = float64(time.Since(t0).Nanoseconds()) / float64(iters)
	}
	sort.Float64s(samples)
	med := samples[len(samples)/2]
	p95 := samples[(len(samples)*95)/100]
	ops := 0.0
	if med > 0 {
		ops = 1e9 / med
	}
	fmt.Printf("{\"lang\":\"go_cgo\",\"bench\":\"%s\",\"median_ns\":%.3f,\"p95_ns\":%.3f,\"ops_per_sec\":%.1f}\n",
		name, med, p95, ops)
}

func TestRunBenchmarks(t *testing.T) {
	if err := VerifyABI(); err != nil {
		t.Fatalf("VerifyABI: %v", err)
	}
	c10k := make([]BenchCandle, 10000)
	open10k := make([]float64, 10000)
	close10k := make([]float64, 10000)
	for i := 0; i < 10000; i++ {
		o := 100.0 + float64(i)*0.25
		cl := o + 0.5
		c10k[i] = BenchCandle{Ts: int64(i), Open: o, Close: cl}
		open10k[i] = o
		close10k[i] = cl
	}
	c1k := c10k[:1000]
	open1k := open10k[:1000]
	close1k := close10k[:1000]
	book10k := NewSoaCandleBook(10000)
	defer book10k.Close()

	var acc int64
	runGoBench("tier0_add_cents", 200000, func() {
		acc = AddCents(acc, 7)
	})
	benchSinkI64 = acc

	runGoBench("tier1_pod_1k", 10000, func() {
		benchSinkF64 = SumCandles(c1k)
	})
	runGoBench("tier1_pod_10k", 2000, func() {
		benchSinkF64 = SumCandles(c10k)
	})
	runGoBench("tier1_soa_1k", 10000, func() {
		benchSinkF64 = SumSoaColumns(open1k, close1k)
	})
	runGoBench("tier1_soa_10k", 2000, func() {
		benchSinkF64 = SumSoaColumns(open10k, close10k)
	})
	runGoBench("tier1_soa_book_10k", 2000, func() {
		benchSinkF64 = book10k.SumSpread()
	})
	runGoBench("tier2_small_str", 20000, func() {
		s, _ := EchoSmallStr("blood-plasma-ffi")
		benchSinkStr = s
	})
	runGoBench("tier2_snapshot", 10000, func() {
		snap, _ := BuildSnapshot(42)
		benchSinkInt = len(snap.Tags)
	})
	runGoBench("tier2_spill_64k", 1000, func() {
		s, _ := BuildSpillPayload(65536)
		benchSinkInt = len(s)
	})
}
