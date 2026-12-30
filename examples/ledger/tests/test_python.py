import asyncio
import os
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "examples/ledger/bindings/python"))

from ledger import Candle, LedgerError_InsufficientFunds, LedgerError_InvalidAmount, LedgerLibrary, PlasmaTrapError


class TestAuditSink:
    def __init__(self) -> None:
        self.fee_calls = 0
        self.tx_calls = 0
        self.fail_next = False
        self.crash_next = False
        self.big_reply = False
        self.reentrant_target = None
        self.saw_reentrant = False

    def fee_override(self, amount_cents: int) -> int:
        self.fee_calls += 1
        return amount_cents // 10

    def on_tx(self, owner: str, delta_cents: int) -> str:
        self.tx_calls += 1
        if self.reentrant_target is not None:
            t = self.reentrant_target
            self.reentrant_target = None
            try:
                t.deposit_audited(1, "nested", self)
            except RuntimeError as e:
                if "status 4" in str(e):
                    self.saw_reentrant = True
        if self.crash_next:
            raise ValueError("unexpected python callback bug")
        if self.fail_next:
            raise LedgerError_InsufficientFunds(available=88, requested=delta_cents)
        if self.big_reply:
            return "P" * 5200
        return f"py:{owner}:{delta_cents}"


_lib_ext = "dylib" if sys.platform == "darwin" else "so"
lib = LedgerLibrary(Path(os.environ.get("LEDGER_LIB", ROOT / f"target/libledger_plasma.{_lib_ext}")))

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

    # Bidirectional foreign service tests
    sink = TestAuditSink()
    assert lib.audited_transfer("Dave", 1000, sink) == "py:Dave:900|net=900|fee=100"
    assert sink.fee_calls == 1 and sink.tx_calls == 1

    # Typed error propagation Python -> Blood -> Python
    sink.fail_next = True
    try:
        lib.audited_transfer("Dave", 1000, sink)
        raise AssertionError("expected LedgerError_InsufficientFunds")
    except LedgerError_InsufficientFunds as e:
        assert e.available == 88 and e.requested == 900
    sink.fail_next = False

    # Reverse spill (> 4 KiB)
    sink.big_reply = True
    big_x = lib.audited_transfer("Dave", 1000, sink)
    assert len(big_x) > 5200 and big_x.endswith("|net=900|fee=100")
    sink.big_reply = False

    # Audited deposit rollback + re-entrancy protection (STATUS_REENTRANT = 4)
    sink.fail_next = True
    try:
        acct.deposit_audited(500, "rejected", sink)
        raise AssertionError("expected InsufficientFunds")
    except LedgerError_InsufficientFunds:
        pass
    assert acct.balance() == 1300
    sink.fail_next = False

    sink.reentrant_target = acct
    dep = acct.deposit_audited(400, "py-audit", sink)
    assert sink.saw_reentrant
    assert dep == "py:Dave:400|bal=1700"
    assert acct.balance() == 1700

    # Unexpected non-contract Python exception -> clean STATUS_CALLBACK_FAILED (5) with handle restoration!
    sink.crash_next = True
    try:
        lib.audited_transfer("Dave", 1000, sink)
        raise AssertionError("expected RuntimeError on callback crash")
    except RuntimeError as e:
        assert "status 5" in str(e), f"unexpected error: {e}"

    try:
        acct.deposit_audited(999, "crash", sink)
        raise AssertionError("expected RuntimeError on stateful method callback crash")
    except RuntimeError as e:
        assert "status 5" in str(e), f"unexpected error: {e}"
    assert acct.balance() == 1700
    sink.crash_next = False

    recovered = acct.deposit_audited(100, "after-crash", sink)
    assert recovered == "py:Dave:100|bal=1800"
    assert acct.balance() == 1800

    # Zero-polling asyncio async/await, structured Task cancellation, bounded push streams & watch
    async def test_async_and_streams() -> None:
        q = await lib.fetch_quote_async("BTC", 5)
        assert q == "QUOTE:BTC@5ms"

        try:
            await lib.fetch_quote_async("", 0)
            raise AssertionError("expected LedgerError_InvalidAmount")
        except LedgerError_InvalidAmount:
            pass

        t0 = time.monotonic()
        slow = asyncio.create_task(lib.fetch_quote_async("SLOW", 10_000))
        await asyncio.sleep(0.025)
        slow.cancel()
        try:
            await slow
            raise AssertionError("expected CancelledError")
        except asyncio.CancelledError:
            pass
        assert time.monotonic() - t0 < 2.0

        ticks = [c async for c in lib.stream_ticks("BTC", 5, 0, capacity=2)]
        assert len(ticks) == 5 and ticks[0].ts == 1 and ticks[4].ts == 5

        # Un-iterated lazy stream generator must NOT start a Blood producer or leak handles
        _unused_stream = lib.stream_ticks("UNUSED", 1000, 50, capacity=2)
        del _unused_stream

        # Verify aclose() synchronously tears down the inner _iter_stream (stream_close + stream_free)
        closed_subs: list[int] = []
        orig_iter_stream = lib._iter_stream
        async def _tracking_iter_stream(sub_handle: int, decode_fn):
            inner = orig_iter_stream(sub_handle, decode_fn)
            try:
                async for it in inner:
                    yield it
            finally:
                await inner.aclose()
                closed_subs.append(sub_handle)
        lib._iter_stream = _tracking_iter_stream  # type: ignore[method-assign]
        try:
            t1 = time.monotonic()
            agen = lib.stream_ticks("LONG", 1000, 50, capacity=2)
            first = await anext(agen)
            assert first.ts == 1
            assert closed_subs == []
            await agen.aclose()
            assert len(closed_subs) == 1, f"expected synchronous aclose teardown, got {closed_subs}"
            assert time.monotonic() - t1 < 2.0
        finally:
            lib._iter_stream = orig_iter_stream  # type: ignore[method-assign]

        # Un-iterated events_stream() must not leak a watcher
        _unused_ev = acct.events_stream()
        del _unused_ev

        received: list[int] = []
        async def reader() -> None:
            async for ev in acct.events_stream():
                received.append(ev.balance_cents)
                if len(received) >= 2:
                    break
        rtask = asyncio.create_task(reader())
        await asyncio.sleep(0.02)
        acct.deposit(50, "py-watch")
        await asyncio.wait_for(rtask, timeout=2.0)
        assert received == [1800, 1850], f"unexpected watch balances: {received}"

        # Cross-thread async worker trap propagates cleanly as PlasmaTrapError
        try:
            await lib.fetch_quote_async("__TRAP__", 0)
            raise AssertionError("expected PlasmaTrapError from trapped async worker")
        except PlasmaTrapError as e:
            assert e.code == 1 and "integer_overflow" in e.trap_message, f"unexpected async trap: {e}"

        # Cross-thread StreamSink worker trap yields buffered items first, then raises PlasmaTrapError
        seen_ts: list[int] = []
        try:
            async for c in lib.stream_ticks("__TRAP__", 2, 0, capacity=4):
                seen_ts.append(c.ts)
            raise AssertionError("expected PlasmaTrapError from trapped stream producer")
        except PlasmaTrapError as e:
            assert e.code == 1 and "integer_overflow" in e.trap_message, f"unexpected stream trap: {e}"
        assert seen_ts == [1, 2], f"expected buffered items before trap, got {seen_ts}"

    asyncio.run(test_async_and_streams())

    # Intentional Blood traps surface as catchable PlasmaTrapError (never silent 0 or crash)
    with lib.thread_scope():
        try:
            lib.add_cents((1 << 63) - 1, 1)
            raise AssertionError("expected PlasmaTrapError on integer_overflow")
        except PlasmaTrapError as e:
            assert e.code != 0 and "integer_overflow" in e.trap_message, f"unexpected trap: {e}"

        try:
            lib.checked_positive(0)
            raise AssertionError("expected PlasmaTrapError on requires_violation")
        except PlasmaTrapError as e:
            assert e.code != 0 and "requires_violation" in e.trap_message, f"unexpected trap: {e}"
        assert lib.checked_positive(13) == 13

        try:
            acct.note_at(999)
            raise AssertionError("expected PlasmaTrapError on bounds_check")
        except PlasmaTrapError as e:
            assert e.code != 0 and "bounds_check" in e.trap_message, f"unexpected trap: {e}"
        assert acct.note_at(0) == "payroll"
        assert lib.last_trap() is None

        # Service-method mutating trap poisons handle -> status 8 (NOT status 4) + clean close
        with lib.create_ledger("DoomedSvc", 100) as doomed:
            try:
                doomed.deposit_audited((1 << 63) - 1, "ov", sink)
                raise AssertionError("expected PlasmaTrapError on deposit_audited overflow")
            except PlasmaTrapError as e:
                assert e.code == 1 and "integer_overflow" in e.trap_message, f"unexpected trap: {e}"
            try:
                doomed.deposit(1, "after")
                raise AssertionError("expected poisoned status 8 RuntimeError")
            except RuntimeError as e:
                assert "status 8" in str(e), f"expected status 8, got: {e}"

        # Nested thread_scope + explicit unregister_current_thread + re-entry
        with lib.thread_scope():
            assert lib.checked_positive(5) == 5
    lib.unregister_current_thread()
    assert lib.checked_positive(6) == 6

print("PASS: Python 3 ctypes live test (with services, asyncio/cancel, push streams, watch & trap firewall)!")
