# Ledger Example (`ledger`)

Core showcase exercising Blood Plasma across **8 live host languages** from a single Blood contract ([`ledger.blood`](ledger.blood)):

- Tier 0 register scalars (`add_cents`, `fee_bps`, `checked_positive` with `requires`)
- Tier 1 zero-copy `@repr(C)` `Candle` struct & `[Candle]` slice (`candle_mid`, `sum_candles`)
- Tier 2 `PWF v1` strings, `AccountSnapshot`, and > 4 KiB `std.hot` spill (`large_report`)
- Typed `fails { LedgerError }` errors & `needs { AuditSink }` bidirectional callbacks (including `STATUS_REENTRANT = 4`)
- Observable `Ledger` object (`@plasma_rt.Object(observable: true)`), async `fetch_quote_async` + cancellation, push stream `stream_ticks`, and trap propagation

## Run Locally

```sh
blood build ledger --emit cdylib -o target/libledger_plasma.dylib   # .so on Linux
bash scripts/build_wasm.sh ledger target/ledger_plasma.wasm
sh scripts/verify_all.sh
```

Generated artifacts live in `bindings/` and `ledger_plasma_ffi.blood` (never hand-edit; regenerate with `target/plasma generate`).
