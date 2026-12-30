extern crate ledger_plasma;

use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};

struct TestAuditSink {
    fee_calls: AtomicI64,
    tx_calls: AtomicI64,
    fail_next: AtomicBool,
    panic_next: AtomicBool,
    big_reply: AtomicBool,
}

impl TestAuditSink {
    fn new() -> Self {
        Self {
            fee_calls: AtomicI64::new(0),
            tx_calls: AtomicI64::new(0),
            fail_next: AtomicBool::new(false),
            panic_next: AtomicBool::new(false),
            big_reply: AtomicBool::new(false),
        }
    }
}

impl ledger_plasma::AuditSink for TestAuditSink {
    fn fee_override(&self, amount_cents: i64) -> i64 {
        self.fee_calls.fetch_add(1, Ordering::SeqCst);
        amount_cents / 25
    }

    fn on_tx(&self, owner: &str, delta_cents: i64) -> Result<String, ledger_plasma::LedgerError> {
        self.tx_calls.fetch_add(1, Ordering::SeqCst);
        if self.panic_next.load(Ordering::SeqCst) {
            panic!("unexpected rust callback panic");
        }
        if self.fail_next.load(Ordering::SeqCst) {
            return Err(ledger_plasma::LedgerError::InsufficientFunds {
                available: 75,
                requested: delta_cents,
            });
        }
        if self.big_reply.load(Ordering::SeqCst) {
            return Ok("R".repeat(5200));
        }
        Ok(format!("rs:{}:{}", owner, delta_cents))
    }
}

fn main() {
    ledger_plasma::verify_abi().expect("ABI hash mismatch");
    assert_eq!(ledger_plasma::add_cents(150, 275), 425);
    assert_eq!(ledger_plasma::fee_bps(10_000, 25), 25);

    let candles = [
        ledger_plasma::Candle { ts: 1, open: 10.0, close: 12.5 },
        ledger_plasma::Candle { ts: 2, open: 12.5, close: 15.0 },
    ];
    assert_eq!(ledger_plasma::candle_mid(candles[0]), 11.25);
    assert_eq!(ledger_plasma::sum_candles(&candles), 5.0);
    assert_eq!(ledger_plasma::greet_owner("Rust"), "Blood Plasma welcomes Rust!");

    let mut acct = ledger_plasma::Ledger::new("Carol", 1000).expect("new ledger");
    assert_eq!(acct.balance(), 1000);
    assert_eq!(acct.deposit(500, "payroll").unwrap(), 1500);
    assert_eq!(acct.withdraw(200, "coffee").unwrap(), 1300);

    let err = acct.withdraw(5000, "yacht").unwrap_err();
    assert_eq!(
        err,
        ledger_plasma::LedgerError::InsufficientFunds {
            available: 1300,
            requested: 5000
        }
    );

    let snap = acct.snapshot();
    assert_eq!(snap.owner, "Carol");
    assert_eq!(snap.balance_cents, 1300);
    assert_eq!(snap.notes, vec!["payroll", "coffee"]);
    assert_eq!(snap.last_memo.as_deref(), Some("coffee"));

    let big = acct.large_report(300);
    assert!(big.len() > 6000);
    assert!(big.contains("[299] owner=Carol balance=1300"));

    // Bidirectional foreign service tests
    let sink = TestAuditSink::new();
    let xfer = ledger_plasma::audited_transfer("Carol", 1000, &sink).expect("audited_transfer");
    assert_eq!(xfer, "rs:Carol:960|net=960|fee=40");
    assert_eq!(sink.fee_calls.load(Ordering::SeqCst), 1);
    assert_eq!(sink.tx_calls.load(Ordering::SeqCst), 1);

    // Typed error propagation Rust -> Blood -> Rust
    sink.fail_next.store(true, Ordering::SeqCst);
    let cb_err = ledger_plasma::audited_transfer("Carol", 1000, &sink).unwrap_err();
    assert_eq!(
        cb_err,
        ledger_plasma::LedgerError::InsufficientFunds {
            available: 75,
            requested: 960,
        }
    );
    sink.fail_next.store(false, Ordering::SeqCst);

    // Reverse spill (> 4 KiB)
    sink.big_reply.store(true, Ordering::SeqCst);
    let big_xfer = ledger_plasma::audited_transfer("Carol", 1000, &sink).expect("big_xfer");
    assert!(big_xfer.len() > 5200 && big_xfer.ends_with("|net=960|fee=40"));
    sink.big_reply.store(false, Ordering::SeqCst);

    // Audited object method + rollback on service error
    sink.fail_next.store(true, Ordering::SeqCst);
    assert!(acct.deposit_audited(700, "blocked", &sink).is_err());
    assert_eq!(acct.balance(), 1300);
    sink.fail_next.store(false, Ordering::SeqCst);

    let dep = acct.deposit_audited(300, "rs-audit", &sink).expect("deposit_audited");
    assert_eq!(dep, "rs:Carol:300|bal=1600");
    assert_eq!(acct.balance(), 1600);

    // Unexpected Rust callback panic caught by catch_unwind -> clean STATUS_CALLBACK_FAILED (5) with handle restoration!
    sink.panic_next.store(true, Ordering::SeqCst);
    let panic_res = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let _ = ledger_plasma::audited_transfer("Carol", 1000, &sink);
    }));
    assert!(panic_res.is_err());

    // Panic inside stateful Ledger.deposit_audited must restore the leased handle cleanly (no .Busy poisoning)
    let method_panic_res = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let _ = acct.deposit_audited(999, "crash", &sink);
    }));
    assert!(method_panic_res.is_err());
    assert_eq!(acct.balance(), 1600);
    sink.panic_next.store(false, Ordering::SeqCst);

    let recovered = acct.deposit_audited(100, "after-crash", &sink).expect("recovered deposit_audited");
    assert_eq!(recovered, "rs:Carol:100|bal=1700");
    assert_eq!(acct.balance(), 1700);

    println!("PASS: Rust live test (with bidirectional services, reverse spill & typed errors)!");
}
