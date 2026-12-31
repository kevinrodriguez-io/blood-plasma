# Object Handles & Concurrency Model

Authoritative implementation: [`pkg/plasma_rt/handles.blood`](../../pkg/plasma_rt/handles.blood), [`pkg/plasma_rt/lib.blood`](../../pkg/plasma_rt/lib.blood), and [`pkg/plasma_rt/stream.blood`](../../pkg/plasma_rt/stream.blood).

## `SyncObjectBox<T>` (Non-Observable Objects)

Stored in Blood's `std.hot` table behind an opaque `u64` handle:
- `cell`: `Shared<Mutex<SharedObjCellState<T>>>` holding `Option<Shared<T>>`.
- `flags`: `Shared<Atomic<u64>>` encoding lifecycle and callback state.
- `service_guard`: `Shared<Mutex<()>>` serializing foreign service callbacks on the handle.
- `readers`: `Shared<ReaderTracker>` providing **8-stripe** CAS-reserved parallel read slots so concurrent read-only calls borrow `Shared<T>` with O(1) zero-copy access.

## Handle Flag Bits (`OBJ_FLAG_*`)

- Bit `0` (`OBJ_FLAG_DROPPED = 1`): set by `handle_drop*`; deferred-drop safe while another thread holds a lease.
- Bit `1` (`OBJ_FLAG_POISONED = 2`): set if a mutating or service-bearing call traps. Subsequent Tier 2 calls return `STATUS_POISONED (8)`; Direct-mode calls trigger `poisoned_handle_trap()` (`requires_violation`).
- Bits `2..63` (`OBJ_FLAG_CB_UNIT = 4`): counter of active foreign service callbacks on this handle, distinguishing live re-entrancy (`STATUS_REENTRANT = 4`) from post-trap WASM lock poisoning (`STATUS_POISONED = 8`) even across nested callbacks.

## Observable Objects (`NotifyHub`)

Objects marked `@plasma_rt.Object(observable: true)` (or `@derive(plasma_rt.Observable)`) attach a `NotifyHub` that increments a shared revision on each mutation and pushes coalescing wake tokens to `<pfx>_watch_next` consumers with zero polling.

## `abi_hash` (FNV-1a)

[`pkg/plasma_rt/handles.blood`](../../pkg/plasma_rt/handles.blood) defines `FNV_OFFSET_BASIS = 14695981039346656037` and `FNV_PRIME = 1099511628211` for computing the 64-bit contract fingerprint verified at runtime via `<pfx>_abi_hash()`.
