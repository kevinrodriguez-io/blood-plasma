# Errors, Traps & Foreign Service Callbacks

Blood Plasma separates **recoverable typed errors** (`fails { E }`), **unrecoverable Blood traps** (`requires`, bounds checks, overflow), and **bidirectional host callbacks** (`needs { Service }`).

## 1. Typed Errors (`fails { E }`)

Mark error enums with `@derive(plasma_rt.Error)`. Any function or method with a `fails { ... }` row automatically lowers to **Tier 2 (`PWF v1`)** so structured payloads cross FFI without loss:

```blood
@derive(Copy, Eq, Show, plasma_rt.Error)
pub enum LedgerError {
    InsufficientFunds { available: i64, requested: i64 }
    InvalidAmount
}

@derive(plasma_rt.Export)
pub fn Ledger.withdraw(mut l: Ledger, amount: i64, memo: str) -> i64 fails { LedgerError } {
    if amount <= 0 { fail .InvalidAmount }
    if amount > l.balance_cents {
        fail .InsufficientFunds { available: l.balance_cents, requested: amount }
    }
    l.balance_cents -= amount
    l.balance_cents
}
```

Multiple error types in a single `fails { ParseErr, IoErr }` row (as in [`examples/rich_ffi/rich.blood`](../../examples/rich_ffi/rich.blood)) synthesize a discriminated union across target languages.

| Target | Idiomatic Surface |
|---|---|
| Swift 6 | `throws(LedgerError)` |
| Kotlin | `sealed class LedgerError(message: String) : Exception(message)` |
| TypeScript | `LedgerError` class with discriminated `.detail` union |
| Python | `LedgerError_<Variant>` exception subclasses |
| Rust | `Result<T, LedgerError>` |
| C# | Typed exception hierarchy |
| Go | `(T, error)` |
| WIT | `result<T, ledger-error>` |

## 2. Blood Runtime Traps

Violated `requires` preconditions, slice bounds checks, or integer overflows are caught at the FFI boundary and surfaced as `PlasmaTrapError` (never crashing the host process directly on native):
- **Native hosts** check `<rt_prefix>_last_trap_code()` and `<rt_prefix>_last_trap_msg()` (plus `<rt_prefix>_cdylib_last_trap()`).
- **WASM32 hosts** read `__blood_last_trap_ptr` and `blood_last_trap_code`. On Blood `0.0.27+`, a trap permanently retires that freestanding `wasm32` instance; generated TS/JS bindings skip `blood_free` cleanup on retired instances, fail closed on subsequent calls, and require reloading a fresh instance via `load()` / `loadUrl()`.
- **Poisoning (native):** if a mutating method traps while holding an object handle, the handle is marked `OBJ_FLAG_POISONED (2)`. Subsequent Tier 2 calls return `STATUS_POISONED (8)`; Direct-mode calls raise a recoverable `requires_violation` trap.

## 3. Foreign Service Callbacks (`needs { Service }`)

Annotate a `service` with `@derive(plasma_rt.Service)` to call back into the host language synchronously—including typed error propagation back into Blood:

```blood
@derive(plasma_rt.Service)
pub service AuditSink {
    /// Tier 0 direct callback (register args/return)
    fn fee_override(amount_cents: i64) -> i64
    /// Tier 2 wire callback propagating `fails { LedgerError }` back into Blood
    fn on_tx(owner: str, delta_cents: i64) -> str fails { LedgerError }
}
```

- **Native:** emitted as a 64-bit `@repr(C)` vtable (`<pfx>_<Service>_vtable`) with `ctx`, `drop_fn`, and per-op function pointers. Static assertions verify vtable size/alignment.
- **WASM32:** emitted as `env.plasma_cb_*` host imports (linked via `--allow-undefined` in [`scripts/blood_wasm_ld.sh`](../../scripts/blood_wasm_ld.sh)). Responses larger than 4 KiB spill across linear memory via `<pfx>_buf_create`.
- **Unexpected host exceptions/panics:** caught at the generated wrapper boundary and surfaced to Blood/caller as `STATUS_CALLBACK_FAILED (5)`.
- **Nested re-entrancy:** if a foreign callback attempts to call back into the **same** checked-out object handle, Blood Plasma rejects it cleanly with `STATUS_REENTRANT (4)` rather than deadlocking or corrupting state.

> **Note on `std.Unsafe`:** Generated `layer S.Foreign` blocks wrap `extern service` dispatch in `provide { std.Unsafe }`. `pkg/plasma_rt/` itself and all non-service generated glue contain zero `std.Unsafe`.
