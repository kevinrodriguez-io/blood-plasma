import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "examples/ledger/bindings/python"))

from ledger import Candle, LedgerError_InsufficientFunds, LedgerLibrary

lib = LedgerLibrary(ROOT / "target/libledger_plasma.dylib")

assert lib.add_cents(150, 275) == 425
assert lib.fee_bps(10_000, 25) == 25

candles = [Candle(ts=1, open=10.0, close=12.5), Candle(ts=2, open=12.5, close=15.0)]
assert lib.candle_mid(candles[0]) == 11.25
assert lib.sum_candles(candles) == 5.0
assert lib.greet_owner("Python") == "Blood Plasma welcomes Python!"

with lib.create_ledger("Dave", 1000) as acct:
    assert acct.balance() == 1000
    assert acct.deposit(500, "payroll") == 1500
    assert acct.withdraw(200, "coffee") == 1300

    try:
        acct.withdraw(5000, "yacht")
        raise AssertionError("expected InsufficientFunds")
    except LedgerError_InsufficientFunds as e:
        assert e.available == 1300
        assert e.requested == 5000

    snap = acct.snapshot()
    assert snap.owner == "Dave"
    assert snap.balance_cents == 1300
    assert snap.notes == ["payroll", "coffee"]
    assert snap.last_memo == "coffee"

    big = acct.large_report(300)
    assert len(big) > 6000
    assert "[299] owner=Dave balance=1300" in big

print("PASS: Python 3 ctypes live test against Blood arm64 dylib!")
