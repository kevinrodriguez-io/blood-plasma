package ledger

import (
	"context"
	"errors"
	"fmt"
	"math"
	"strings"
	"testing"
	"time"
)

type testAuditSink struct {
	feeCalls     int
	txCalls      int
	failNext     bool
	panicNext    bool
	bigReply     bool
	reentrant    *Ledger
	sawReentrant bool
}

func (s *testAuditSink) FeeOverride(amountCents int64) int64 {
	s.feeCalls++
	return amountCents / 20
}

func (s *testAuditSink) OnTx(owner string, deltaCents int64) (string, error) {
	s.txCalls++
	if s.reentrant != nil {
		target := s.reentrant
		s.reentrant = nil
		_, err := target.DepositAudited(1, "nested", s)
		if err != nil && strings.Contains(err.Error(), "status 4") {
			s.sawReentrant = true
		}
	}
	if s.panicNext {
		panic("unexpected go callback panic")
	}
	if s.failNext {
		return "", &LedgerError{
			Tag:                        0,
			Kind:                       "InsufficientFunds",
			InsufficientFundsAvailable: 99,
			InsufficientFundsRequested: deltaCents,
		}
	}
	if s.bigReply {
		return strings.Repeat("G", 5200), nil
	}
	return fmt.Sprintf("go:%s:%d", owner, deltaCents), nil
}

func TestLedgerLive(t *testing.T) {
	if err := VerifyABI(); err != nil {
		t.Fatalf("VerifyABI failed: %v", err)
	}
	if got := AddCents(150, 275); got != 425 {
		t.Fatalf("AddCents = %d, want 425", got)
	}
	if got := FeeBps(10000, 25); got != 25 {
		t.Fatalf("FeeBps = %d, want 25", got)
	}

	candles := []Candle{
		{Ts: 1, Open: 10.0, Close: 12.5},
		{Ts: 2, Open: 12.5, Close: 15.0},
	}
	if got := CandleMid(candles[0]); got != 11.25 {
		t.Fatalf("CandleMid = %v, want 11.25", got)
	}
	if got := SumCandles(candles); got != 5.0 {
		t.Fatalf("SumCandles = %v, want 5.0", got)
	}

	msg, err := GreetOwner("Go")
	if err != nil || msg != "Blood Plasma welcomes Go!" {
		t.Fatalf("GreetOwner = %q, %v", msg, err)
	}

	acct, err := NewLedger("Eve", 1000)
	if err != nil {
		t.Fatalf("NewLedger: %v", err)
	}
	defer acct.Close()

	if acct.Balance() != 1000 {
		t.Fatalf("Balance = %d", acct.Balance())
	}
	if bal, err := acct.Deposit(500, "payroll"); err != nil || bal != 1500 {
		t.Fatalf("Deposit = %d, %v", bal, err)
	}
	if bal, err := acct.Withdraw(200, "coffee"); err != nil || bal != 1300 {
		t.Fatalf("Withdraw = %d, %v", bal, err)
	}
	_, err = acct.Withdraw(5000, "yacht")
	var le *LedgerError
	if !errors.As(err, &le) || le.Kind != "InsufficientFunds" || le.InsufficientFundsAvailable != 1300 || le.InsufficientFundsRequested != 5000 {
		t.Fatalf("unexpected withdraw error: %v", err)
	}

	snap, err := acct.Snapshot()
	if err != nil || snap.Owner != "Eve" || snap.BalanceCents != 1300 || len(snap.Notes) != 2 || snap.LastMemo == nil || *snap.LastMemo != "coffee" {
		t.Fatalf("unexpected snapshot: %+v, err=%v", snap, err)
	}

	big, err := acct.LargeReport(300)
	if err != nil || len(big) <= 6000 || !strings.Contains(big, "[299] owner=Eve balance=1300") {
		t.Fatalf("unexpected large report len=%d err=%v", len(big), err)
	}

	// Bidirectional foreign service tests
	sink := &testAuditSink{}
	xfer, err := AuditedTransfer("Eve", 1000, sink)
	if err != nil || xfer != "go:Eve:950|net=950|fee=50" || sink.feeCalls != 1 || sink.txCalls != 1 {
		t.Fatalf("AuditedTransfer = %q err=%v calls=(%d,%d)", xfer, err, sink.feeCalls, sink.txCalls)
	}

	// Typed error propagation Go -> Blood -> Go
	sink.failNext = true
	_, err = AuditedTransfer("Eve", 1000, sink)
	var cbErr *LedgerError
	if !errors.As(err, &cbErr) || cbErr.Kind != "InsufficientFunds" || cbErr.InsufficientFundsAvailable != 99 || cbErr.InsufficientFundsRequested != 950 {
		t.Fatalf("unexpected callback error: %v", err)
	}
	sink.failNext = false

	// Reverse spill (> 4 KiB)
	sink.bigReply = true
	bigX, err := AuditedTransfer("Eve", 1000, sink)
	if err != nil || len(bigX) <= 5200 || !strings.HasSuffix(bigX, "|net=950|fee=50") {
		t.Fatalf("reverse spill failed: len=%d err=%v", len(bigX), err)
	}
	sink.bigReply = false

	// Audited object deposit rollback + re-entrancy protection
	sink.failNext = true
	if _, err := acct.DepositAudited(500, "blocked", sink); err == nil {
		t.Fatalf("expected error from DepositAudited")
	}
	if acct.Balance() != 1300 {
		t.Fatalf("balance mutated on failed audited deposit: %d", acct.Balance())
	}
	sink.failNext = false

	sink.reentrant = acct
	dep, err := acct.DepositAudited(350, "go-audit", sink)
	if err != nil || !sink.sawReentrant || dep != "go:Eve:350|bal=1650" || acct.Balance() != 1650 {
		t.Fatalf("DepositAudited = %q err=%v reentrant=%v bal=%d", dep, err, sink.sawReentrant, acct.Balance())
	}

	// Unexpected Go panic inside callback -> clean STATUS_CALLBACK_FAILED (5) with handle restoration!
	sink.panicNext = true
	_, err = AuditedTransfer("Eve", 1000, sink)
	if err == nil || !strings.Contains(err.Error(), "status 5") {
		t.Fatalf("expected status 5 error on callback panic, got: %v", err)
	}

	_, err = acct.DepositAudited(999, "crash", sink)
	if err == nil || !strings.Contains(err.Error(), "status 5") {
		t.Fatalf("expected status 5 error on DepositAudited panic, got: %v", err)
	}
	if acct.Balance() != 1650 {
		t.Fatalf("balance corrupted or poisoned after callback panic: %d", acct.Balance())
	}
	sink.panicNext = false

	recovered, err := acct.DepositAudited(100, "after-crash", sink)
	if err != nil || recovered != "go:Eve:100|bal=1750" || acct.Balance() != 1750 {
		t.Fatalf("post-crash DepositAudited failed: %q err=%v bal=%d", recovered, err, acct.Balance())
	}

	// Zero-polling async with context.Context, structured timeout cancellation, bounded push streams & WatchEvents
	quote, err := FetchQuoteAsync(context.Background(), "BTC", 5)
	if err != nil || quote != "QUOTE:BTC@5ms" {
		t.Fatalf("FetchQuoteAsync = %q err=%v", quote, err)
	}
	_, err = FetchQuoteAsync(context.Background(), "", 0)
	var asyncErr *LedgerError
	if !errors.As(err, &asyncErr) || asyncErr.Kind != "InvalidAmount" {
		t.Fatalf("expected InvalidAmount from FetchQuoteAsync, got: %v", err)
	}

	t0 := time.Now()
	cctx, cancel := context.WithTimeout(context.Background(), 25*time.Millisecond)
	defer cancel()
	_, err = FetchQuoteAsync(cctx, "SLOW", 10000)
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("expected DeadlineExceeded on cancelled async, got: %v", err)
	}
	if time.Since(t0) > 2*time.Second {
		t.Fatalf("async cancellation took too long: %v", time.Since(t0))
	}

	// Bounded push stream (capacity=2, count=5 -> exercises real backpressure)
	tickCh, err := StreamTicks(context.Background(), "BTC", 5, 0, 2)
	if err != nil {
		t.Fatalf("StreamTicks: %v", err)
	}
	var gotTicks []Candle
	for c := range tickCh {
		gotTicks = append(gotTicks, c)
	}
	if len(gotTicks) != 5 || gotTicks[0].Ts != 1 || gotTicks[4].Ts != 5 {
		t.Fatalf("unexpected StreamTicks output: %+v", gotTicks)
	}

	// Drop-while-in-flight cancellation on long stream
	t1 := time.Now()
	sctx, scancel := context.WithCancel(context.Background())
	longCh, err := StreamTicks(sctx, "LONG", 1000, 50, 2)
	if err != nil {
		t.Fatalf("long StreamTicks: %v", err)
	}
	firstTick := <-longCh
	if firstTick.Ts != 1 {
		t.Fatalf("unexpected first tick: %+v", firstTick)
	}
	scancel()
	for range longCh {
	}
	if time.Since(t1) > 2*time.Second {
		t.Fatalf("stream cancellation took too long: %v", time.Since(t1))
	}

	// Zero-polling WatchEvents wakes immediately on Deposit
	wctx, wcancel := context.WithCancel(context.Background())
	defer wcancel()
	evCh := acct.WatchEvents(wctx)
	initSnap := <-evCh
	if initSnap.BalanceCents != 1750 {
		t.Fatalf("unexpected initial watch snapshot: %+v", initSnap)
	}
	if _, err := acct.Deposit(50, "go-watch"); err != nil {
		t.Fatalf("Deposit for watch: %v", err)
	}
	select {
	case nextSnap := <-evCh:
		if nextSnap.BalanceCents != 1800 {
			t.Fatalf("unexpected pushed watch snapshot: %+v", nextSnap)
		}
	case <-time.After(2 * time.Second):
		t.Fatalf("timed out waiting for pushed WatchEvents snapshot")
	}
	wcancel()

	// Intentional Blood traps propagate as catchable *PlasmaTrapError (zero crash, zero silent 0)
	_, err = TryAddCents(math.MaxInt64, 1)
	var ovTrap *PlasmaTrapError
	if !errors.As(err, &ovTrap) || ovTrap.Code == 0 || !strings.Contains(ovTrap.Message, "integer_overflow") {
		t.Fatalf("expected integer_overflow PlasmaTrapError, got: %v", err)
	}

	_, err = TryCheckedPositive(0)
	var reqTrap *PlasmaTrapError
	if !errors.As(err, &reqTrap) || reqTrap.Code == 0 || !strings.Contains(reqTrap.Message, "requires_violation") {
		t.Fatalf("expected requires_violation PlasmaTrapError, got: %v", err)
	}
	if v, err := TryCheckedPositive(17); err != nil || v != 17 {
		t.Fatalf("TryCheckedPositive(17) = %d, %v", v, err)
	}

	_, err = acct.NoteAt(999)
	var bcTrap *PlasmaTrapError
	if !errors.As(err, &bcTrap) || bcTrap.Code == 0 || !strings.Contains(bcTrap.Message, "bounds_check") {
		t.Fatalf("expected bounds_check PlasmaTrapError, got: %v", err)
	}
	if note, err := acct.NoteAt(0); err != nil || note != "payroll" {
		t.Fatalf("post-trap NoteAt(0) = %q, %v", note, err)
	}

	// Cross-thread async worker trap propagates cleanly as *PlasmaTrapError
	_, err = FetchQuoteAsync(context.Background(), "__TRAP__", 0)
	var asyncTrap *PlasmaTrapError
	if !errors.As(err, &asyncTrap) || asyncTrap.Code != 1 || !strings.Contains(asyncTrap.Message, "integer_overflow") {
		t.Fatalf("expected async integer_overflow PlasmaTrapError, got: %v", err)
	}

	// Cross-thread StreamSink worker trap yields buffered items first, then surfaces *PlasmaTrapError via TryStreamTicks
	evStream, err := TryStreamTicks(context.Background(), "__TRAP__", 2, 0, 4)
	if err != nil {
		t.Fatalf("TryStreamTicks subscribe failed: %v", err)
	}
	var seenTs []int64
	var streamTrap *PlasmaTrapError
	for ev := range evStream {
		if ev.Err != nil {
			errors.As(ev.Err, &streamTrap)
			break
		}
		seenTs = append(seenTs, ev.Value.Ts)
	}
	if len(seenTs) != 2 || seenTs[0] != 1 || seenTs[1] != 2 {
		t.Fatalf("expected 2 buffered ticks before stream trap, got: %v", seenTs)
	}
	if streamTrap == nil || streamTrap.Code != 1 || !strings.Contains(streamTrap.Message, "integer_overflow") {
		t.Fatalf("expected stream integer_overflow PlasmaTrapError, got: %v", streamTrap)
	}

	// Service-method mutating trap poisons handle -> status 8 (NOT status 4) + clean Close()
	doomed, err := NewLedger("DoomedSvc", 100)
	if err != nil {
		t.Fatalf("NewLedger(DoomedSvc): %v", err)
	}
	_, err = doomed.DepositAudited(math.MaxInt64, "ov", sink)
	var svcTrap *PlasmaTrapError
	if !errors.As(err, &svcTrap) || svcTrap.Code != 1 || !strings.Contains(svcTrap.Message, "integer_overflow") {
		t.Fatalf("expected DepositAudited overflow trap, got: %v", err)
	}
	_, err = doomed.Deposit(1, "after")
	if err == nil || !strings.Contains(err.Error(), "status 8") {
		t.Fatalf("expected status 8 on poisoned handle, got: %v", err)
	}
	if err := doomed.Close(); err != nil {
		t.Fatalf("Close on poisoned handle failed: %v", err)
	}

	// Nested EnterThread() guards + explicit UnregisterCurrentThread() + re-entry
	g1 := EnterThread()
	g2 := EnterThread()
	if v, err := TryCheckedPositive(5); err != nil || v != 5 {
		t.Fatalf("TryCheckedPositive(5) = %d, %v", v, err)
	}
	g2.Leave()
	g1.Leave()
	UnregisterCurrentThread()
	if v, err := TryCheckedPositive(6); err != nil || v != 6 {
		t.Fatalf("TryCheckedPositive(6) after unregister = %d, %v", v, err)
	}
}
