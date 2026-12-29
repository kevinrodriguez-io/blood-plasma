package ledger

import (
	"errors"
	"strings"
	"testing"
)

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
}
