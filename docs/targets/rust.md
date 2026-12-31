# Rust Target

- **Generator:** [`pkg/plasma/gen_rust.blood`](../../pkg/plasma/gen_rust.blood)
- **Output layout:** `lib.rs` (plus `Cargo.toml` and `build.rs` when packed)

## Key Features

- `#[repr(C)]` POD structs with `offset_of!` layout assertions and zero-copy `&[T]` slices.
- `Result<T, E>` for Blood `fails { E }`, `Future` / stream wrappers for async and push streams.
- `Drop`, `Send + Sync` opaque object handles (e.g., `Ledger`, `LedgerWatcher`).
- `BTreeMap` / `BTreeSet` deterministic ordered collections for `Map` / `Set`.
- Rustdoc `///` comments preserved from Blood source; bare code fences are automatically tagged ```` ```text ```` so Blood snippets are never executed as Rust doctests.
- Validated with `rustc --edition 2021 -D warnings` and `rustdoc --test` in CI.

## Idiomatic Usage

```rust
ledger_plasma::verify_abi().expect("ABI hash mismatch");
let candles = [ledger_plasma::Candle { ts: 1, open: 10.0, close: 12.5 }];
let mid = ledger_plasma::candle_mid(candles[0]);

let mut acct = ledger_plasma::Ledger::new("Alice", 1000)?;
let balance = acct.deposit(500, "payroll")?;
```

See [`examples/ledger/tests/test_rust.rs`](../../examples/ledger/tests/test_rust.rs).

## Packaging

```sh
plasma pack rust examples/ledger --out dist/rust --link dylib
plasma pack rust examples/ledger --out dist/rust --link static
```
