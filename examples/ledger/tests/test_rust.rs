extern crate ledger_plasma;

use std::future::Future;
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::sync::Arc;
use std::task::{Context, Poll, Wake, Waker};
use std::time::{Duration, Instant};

struct ThreadWaker(std::thread::Thread);
impl Wake for ThreadWaker {
    fn wake(self: Arc<Self>) { self.0.unpark(); }
}

fn drive_future<F: Future>(mut fut: F) -> F::Output {
    let waker = Waker::from(Arc::new(ThreadWaker(std::thread::current())));
    let mut cx = Context::from_waker(&waker);
    let mut pinned = unsafe { Pin::new_unchecked(&mut fut) };
    loop {
        match pinned.as_mut().poll(&mut cx) {
            Poll::Ready(out) => return out,
            Poll::Pending => std::thread::park(),
        }
    }
}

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

    // Zero-polling Rust Future (with custom Waker!), typed async errors, Drop cancellation,
    // bounded backpressured PlasmaStream, drop-while-in-flight, and Observable Watcher
    let q = drive_future(ledger_plasma::fetch_quote_async("SOL", 5)).expect("async quote");
    assert_eq!(q, "QUOTE:SOL@5ms");

    let async_err = ledger_plasma::fetch_quote_async("", 0).block_on().unwrap_err();
    assert_eq!(async_err, ledger_plasma::PlasmaAsyncError::Error(ledger_plasma::LedgerError::InvalidAmount));

    // Drop-to-cancel mid-flight on 10,000ms Blood sleep completes in < 2s!
    let t0 = Instant::now();
    {
        let mut slow = ledger_plasma::fetch_quote_async("SLOW", 10_000);
        let waker = Waker::from(Arc::new(ThreadWaker(std::thread::current())));
        let mut cx = Context::from_waker(&waker);
        assert!(matches!(Pin::new(&mut slow).poll(&mut cx), Poll::Pending));
        std::thread::sleep(Duration::from_millis(20));
        drop(slow);
    }
    assert!(t0.elapsed() < Duration::from_secs(2));

    // Explicit cancel while polling via Future::poll returns PlasmaAsyncError::Cancelled in < 2s
    let t_cancel = Instant::now();
    let mut slow2 = ledger_plasma::fetch_quote_async("SLOW2", 10_000);
    let waker = Waker::from(Arc::new(ThreadWaker(std::thread::current())));
    let mut cx = Context::from_waker(&waker);
    assert!(matches!(Pin::new(&mut slow2).poll(&mut cx), Poll::Pending));
    std::thread::sleep(Duration::from_millis(20));
    slow2.cancel();
    let cancel_res = drive_future(slow2);
    assert_eq!(cancel_res, Err(ledger_plasma::PlasmaAsyncError::Cancelled));
    assert!(t_cancel.elapsed() < Duration::from_secs(2));

    // Bounded push stream (capacity=2, count=5 -> exercises real backpressure)
    let ticks: Vec<ledger_plasma::Candle> = ledger_plasma::stream_ticks("BTC", 5, 0, 2).collect();
    assert_eq!(ticks.len(), 5);
    assert_eq!(ticks[0].ts, 1);
    assert_eq!(ticks[4].ts, 5);

    // Drop-while-in-flight stream teardown (1000 ticks x 50ms -> dropped in < 2s)
    let t_drop = Instant::now();
    {
        let mut long_stream = ledger_plasma::stream_ticks("LONG", 1000, 50, 2);
        assert_eq!(long_stream.next().unwrap().ts, 1);
    }
    assert!(t_drop.elapsed() < Duration::from_secs(2));

    // Calling block_on() AFTER Future::poll() has already started the worker must wait cleanly via Condvar
    let mut polled_then_block = ledger_plasma::fetch_quote_async("ETH", 15);
    let waker_b = Waker::from(Arc::new(ThreadWaker(std::thread::current())));
    let mut cx_b = Context::from_waker(&waker_b);
    let _ = Pin::new(&mut polled_then_block).poll(&mut cx_b);
    assert_eq!(polled_then_block.block_on().expect("block_on after poll"), "QUOTE:ETH@15ms");

    // Observable push watcher wakes blocked thread immediately on Ledger.deposit,
    // and Sync close(&self) unblocks another waiter immediately with 0
    let watcher = Arc::new(acct.watch());
    let w_bg = Arc::clone(&watcher);
    let w_handle = std::thread::spawn(move || w_bg.wait_next());
    std::thread::sleep(Duration::from_millis(10));
    assert_eq!(acct.deposit(50, "rs-watch").unwrap(), 1750);
    let rev = w_handle.join().unwrap();
    assert!(rev > 0);

    let w_bg2 = Arc::clone(&watcher);
    let w_handle2 = std::thread::spawn(move || w_bg2.wait_next());
    std::thread::sleep(Duration::from_millis(10));
    watcher.close();
    assert_eq!(w_handle2.join().unwrap(), 0);

    // Intentional Blood traps propagate as catchable PlasmaTrapError (never silent 0 or host crash)
    {
        let _guard = ledger_plasma::PlasmaThreadGuard::enter();
        let ov_err = ledger_plasma::try_add_cents(i64::MAX, 1).unwrap_err();
        assert_ne!(ov_err.code, 0);
        assert!(ov_err.message.contains("integer_overflow"), "unexpected trap: {:?}", ov_err);

        let req_err = ledger_plasma::try_checked_positive(0).unwrap_err();
        assert_ne!(req_err.code, 0);
        assert!(req_err.message.contains("requires_violation"), "unexpected trap: {:?}", req_err);
        assert_eq!(ledger_plasma::try_checked_positive(9).unwrap(), 9);

        match acct.try_note_at(999).unwrap_err() {
            ledger_plasma::PlasmaCallError::Trap(bc_err) => {
                assert_ne!(bc_err.code, 0);
                assert!(bc_err.message.contains("bounds_check"), "unexpected trap: {:?}", bc_err);
            }
            other => panic!("expected PlasmaCallError::Trap, got {:?}", other),
        }
        assert_eq!(acct.try_note_at(0).unwrap(), "payroll");
        assert!(ledger_plasma::last_trap().is_none());

        // Cross-thread async worker trap surfaces cleanly via both block_on() and Future::poll()
        match ledger_plasma::fetch_quote_async("__TRAP__", 0).block_on().unwrap_err() {
            ledger_plasma::PlasmaAsyncError::Trap(t) => {
                assert_eq!(t.code, 1);
                assert!(t.message.contains("integer_overflow"), "unexpected async trap: {:?}", t);
            }
            other => panic!("expected PlasmaAsyncError::Trap, got {:?}", other),
        }
        match drive_future(ledger_plasma::fetch_quote_async("__TRAP__", 0)).unwrap_err() {
            ledger_plasma::PlasmaAsyncError::Trap(t) => {
                assert_eq!(t.code, 1);
                assert!(t.message.contains("integer_overflow"), "unexpected polled async trap: {:?}", t);
            }
            other => panic!("expected PlasmaAsyncError::Trap, got {:?}", other),
        }

        // Cross-thread StreamSink worker trap yields buffered items first, then surfaces PlasmaTrapError
        let trap_stream = ledger_plasma::stream_ticks("__TRAP__", 2, 0, 4);
        assert_eq!(trap_stream.try_next_item().unwrap().unwrap().ts, 1);
        assert_eq!(trap_stream.try_next_item().unwrap().unwrap().ts, 2);
        let stream_trap = trap_stream.try_next_item().unwrap_err();
        assert_eq!(stream_trap.code, 1);
        assert!(stream_trap.message.contains("integer_overflow"), "unexpected stream trap: {:?}", stream_trap);
        drop(trap_stream);

        // Mutating method trap poisons handle -> subsequent calls return Status(8) and Drop cleans up
        let mut doomed = ledger_plasma::Ledger::new("Doomed", 100).unwrap();
        match doomed.try_deposit(i64::MAX, "overflow").unwrap_err() {
            ledger_plasma::PlasmaCallError::Trap(t) => {
                assert_eq!(t.code, 1);
                assert!(t.message.contains("integer_overflow"), "unexpected trap: {:?}", t);
            }
            other => panic!("expected PlasmaCallError::Trap, got {:?}", other),
        }
        match doomed.try_note_at(0).unwrap_err() {
            ledger_plasma::PlasmaCallError::Status(8) => {}
            other => panic!("expected PlasmaCallError::Status(8) on poisoned handle, got {:?}", other),
        }
        drop(doomed);

        // Service-method trap also poisons handle -> Status(8) (never Status(4)) and Drop cleans up
        let mut doomed_svc = ledger_plasma::Ledger::new("DoomedSvc", 100).unwrap();
        match doomed_svc.try_deposit_audited(i64::MAX, "overflow", &sink).unwrap_err() {
            ledger_plasma::PlasmaCallError::Trap(t) => {
                assert_eq!(t.code, 1);
                assert!(t.message.contains("integer_overflow"), "unexpected svc trap: {:?}", t);
            }
            other => panic!("expected PlasmaCallError::Trap, got {:?}", other),
        }
        match doomed_svc.try_deposit(1, "after").unwrap_err() {
            ledger_plasma::PlasmaCallError::Status(8) => {}
            other => panic!("expected PlasmaCallError::Status(8) after service trap, got {:?}", other),
        }
        drop(doomed_svc);

        // Nested guard + explicit unregister + re-entry must never double-leave
        {
            let _nested = ledger_plasma::PlasmaThreadGuard::enter();
            assert_eq!(ledger_plasma::try_checked_positive(3).unwrap(), 3);
        }
        ledger_plasma::unregister_current_thread();
        assert_eq!(ledger_plasma::try_checked_positive(4).unwrap(), 4);
        assert!(ledger_plasma::last_trap().is_none());
    }

    println!("PASS: Rust live test (with services, Future/Waker, cancel, push streams, watch & trap firewall)!");
}
