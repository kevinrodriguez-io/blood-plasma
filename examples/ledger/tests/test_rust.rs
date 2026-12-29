extern crate ledger_plasma;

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

    println!("PASS: Rust live test against Blood arm64 dylib!");
}
