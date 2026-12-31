# Objects & UI Stores

Export stateful Blood structs across FFI as opaque, cross-thread `u64` handles with deterministic teardown—and opt into reactive UI stores for **SwiftUI** (`@Observable @MainActor`) and **Jetpack Compose**.

## Declaring an Object

Use `@derive(plasma_rt.Object)`. Unlike `plasma_rt.Data`, object structs **may** hold `priv` fields and heap collections (`Vec<T>`, `std.SoA`, etc.).

```blood
@derive(plasma_rt.Object)
@plasma_rt.Object(observable: true)
pub struct Ledger {
    priv owner: str
    priv balance_cents: i64
    priv notes: Vec<str>
}

@derive(plasma_rt.Export)
pub fn Ledger.new(owner: str, initial_cents: i64) -> Ledger fails { LedgerError } {
    if initial_cents < 0 { fail .InvalidAmount }
    Ledger { owner: owner.clone(), balance_cents: initial_cents, notes: [] }
}

@derive(plasma_rt.Export)
pub fn Ledger.balance(l: Ledger) -> i64 { l.balance_cents }

@derive(plasma_rt.Export)
pub fn Ledger.deposit(mut l: Ledger, amount: i64, memo: str) -> i64 fails { LedgerError } {
    if amount <= 0 { fail .InvalidAmount }
    l.balance_cents += amount
    l.notes.push(memo.clone())
    l.balance_cents
}
```

> `@derive(plasma_rt.Observable)` is available as shorthand when you always want reactive UI stores.

## Method Classification

`plasma` inspects the first parameter and return type to classify each `Type.method`:
- **Constructor** (`Ledger.new(...) -> Ledger`): allocates a `std.hot` handle (`<pfx>_<obj>_new`).
- **Read method** (`l: Ledger`): acquires a zero-copy `Shared<T>` lease across 8 parallel CAS-reserved stripes.
- **Mutating method** (`mut l: Ledger`): serializes on the object's mutex and increments the `NotifyHub` revision for observable objects.
- **Stream method** (`Ledger.events(l: Ledger)` with `StreamSink<T>`): emits a push-driven reactive stream tied to the object.

## Generated Lifetime Management

| Target | Wrapper Pattern |
|---|---|
| Swift 6 | `final class` releasing `<pfx>_<obj>_drop` in `deinit` |
| Kotlin / JVM | `AutoCloseable` (`.use { ... }`) with idempotent `AtomicBoolean` guard |
| TypeScript / JS | `class` implementing `Symbol.dispose` (plus explicit `.close()`/`.dispose()`) |
| Python | Context manager (`with lib.create_ledger(...) as acct:`) |
| Rust | `Drop`, `Send + Sync` |
| C++ | Move-only RAII wrapper |
| C# | `IDisposable` |
| Go | `io.Closer` (`defer acct.Close()`) |

## Reactive UI Stores (`observable: true`)

Every mutating call bumps a shared revision counter and pushes a wake token through `NotifyHub` with **zero polling**:
- **SwiftUI:** emits `<Object>Store` annotated `@Observable @MainActor` (see [`PulseSwiftUIView.swift`](../../apps/pulse/swift/PulseSwiftUIView.swift)).
- **Kotlin / Compose:** emits `<Object>Store` backed by `PulseBoard` / `Ledger` snapshot updates (see [`PulseComposeScreen.kt`](../../apps/pulse/kotlin/PulseComposeScreen.kt)).

For thread-safety internals, read-stripe contention, and trap poisoning (`STATUS_POISONED = 8`), see [Handles & Concurrency](../internals/handles-and-concurrency.md).
