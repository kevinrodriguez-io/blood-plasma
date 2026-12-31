# Swift 6 & SwiftUI Target

- **Generator:** [`pkg/plasma/gen_swift.blood`](../../pkg/plasma/gen_swift.blood)
- **Tier:** First-class (Tier 1)
- **Output layout:** `Package.swift`, `Sources/C<Module>Plasma/{<pfx>.h,module.modulemap}`, `Sources/<Module>Plasma/<Module>.swift`

## Key Features

- Direct C ABI import via Clang `module.modulemap` (no bridging overhead).
- Strict Swift 6 concurrency (`Sendable`) and **typed `throws(E)`** mapped directly from Blood `fails { E }`.
- Zero-copy `@repr(C)` structs verified at runtime by `verifyABI()` via `MemoryLayout<T>.size` / `alignment`.
- Automatic per-thread Blood runtime lifecycle via `pthread_key_t` (calls `blood_thread_leave()` on thread exit); explicit `registerCurrentThread()` / `unregisterCurrentThread()` / `ThreadGuard` also provided.
- **SwiftUI `@Observable @MainActor` stores** (`<Object>Store`) for `@plasma_rt.Object(observable: true)` / `@derive(plasma_rt.Observable)`.
- `AsyncStream<T>` for `@derive(plasma_rt.Stream)` and structured Swift `Task` cancellation for `@derive(plasma_rt.Async)`.
- DocC `///` doc comments emitted verbatim from Blood source.

## Idiomatic Usage

```swift
try LedgerPlasma.verifyABI()

let candles = [Candle(ts: 1, open: 10.0, close: 12.5)]
let total = sumCandles(candles: candles)

let ledger = try Ledger(owner: "Alice", initialCents: 1000)
let afterDep = try ledger.deposit(amount: 500, memo: "payroll")
```

See [`examples/ledger/tests/test_swift.swift`](../../examples/ledger/tests/test_swift.swift) and [`apps/pulse/swift/PulseSwiftUIView.swift`](../../apps/pulse/swift/PulseSwiftUIView.swift).

## Packaging (Apple XCFramework)

```sh
plasma pack apple examples/ledger --out dist/apple --zip
```

Default slices: `macos-arm64`, `ios-arm64`, `ios-sim-arm64`, `visionos-arm64`, `visionos-sim-arm64`. Supports `--rt-prefix`, `--sign`, `--zip` (emits `.sha256`), and `--remote-url`. Minimum platform defaults: macOS `.v15`, iOS `.v17`, visionOS `.v1`.
