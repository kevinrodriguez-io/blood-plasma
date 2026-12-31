# First Library Tutorial

This tutorial walks through creating a minimal Blood package, generating native bindings, and calling it from **Swift 6** and **TypeScript / WebAssembly**.

## 1. Create `package.blood`

Declare `plasma_rt` as a dependency and export your package prefix, `plasma_*` runtime helpers, and `@indirect` callback symbols:

```blood
Package {
    name: "counter"
    version: "0.1.0"
    deps: [
        Dep { name: "plasma_rt" }
    ]
    ffi: Ffi {
        symbols: ["counter_*", "plasma_*", "@indirect"]
    }
}
```

## 2. Write the Blood Contract (`counter.blood`)

Annotate value types, errors, objects, and exported functions with native `@derive(plasma_rt.*)` traits:

```blood
namespace counter

/// Blittable 2D point passed zero-copy across FFI (Tier 1 `@repr(C)`).
@repr(C) @derive(Copy, Eq, Show, plasma_rt.Data)
pub struct Sample {
    pub ts: i64
    pub value: f64
}

/// Typed error mapped to Swift 6 `throws(CounterError)` and JS `CounterError`.
@derive(Copy, Eq, Show, plasma_rt.Error)
pub enum CounterError {
    NonPositiveStep
}

/// Adds a step to a running total (Tier 0 register call).
@derive(plasma_rt.Export)
pub fn add_checked(total: i64, step: i64) -> i64 fails { CounterError } {
    if step <= 0 { fail .NonPositiveStep }
    total + step
}

/// Sums sample values across a zero-copy contiguous `[Sample]` slice (Tier 1).
@derive(plasma_rt.Export)
pub fn sum_samples(samples: [Sample]) -> f64 {
    let acc: f64 = 0.0
    for s in samples { acc = acc + s.value }
    acc
}
```

Typecheck your contract before generating bindings:

```sh
blood check
```

Typos in `@derive` names, private fields in `Data`/`Error`, or borrowing fields fail immediately during `blood check`.

## 3. Generate Blood Glue + Target Bindings

```sh
plasma generate counter.blood \
  --out bindings \
  --targets swift,ts \
  --wit \
  --blood-out counter_plasma_ffi.blood
```

This emits:
- `counter_plasma_ffi.blood` — `@export("counter_*")` entrypoints delegating wire codecs to compiler-derived `plasma_rt.Data` / `plasma_rt.Error` impls.
- `bindings/counter.plasma.ir.json` — canonical, CI-diffable contract IR.
- `bindings/wit/counter.wit` — standard WebAssembly Interface Types schema.
- `bindings/swift/` — SwiftPM package (`CCounterPlasma` C module + `CounterPlasma` Swift 6 wrapper).
- `bindings/ts/` — zero-transpile `counter.ts`, browser-safe `counter.mjs`, and `package.json`.

## 4. Build Native + WebAssembly Binaries

```sh
blood build counter --emit cdylib -o target/libcounter_plasma.dylib   # .so on Linux
bash scripts/build_wasm.sh counter target/counter_plasma.wasm
```

## 5. Call from Swift 6

```swift
try CounterPlasma.verifyABI()
let sum = sumSamples(samples: [Sample(ts: 1, value: 1.5), Sample(ts: 2, value: 2.5)])
do {
    let next = try addChecked(total: 10, step: 5)
    print(next, sum)
} catch let err {
    // err is strongly typed as CounterError
    print("error: \(err)")
}
```

## 6. Call from TypeScript / Node.js or Browser

```ts
import { readFileSync } from "node:fs";
import { CounterModule } from "./bindings/ts/counter.ts";

const mod = await CounterModule.load(readFileSync("target/counter_plasma.wasm"));
console.log(mod.addChecked(10n, 5n));
console.log(mod.sumSamples([{ ts: 1n, value: 1.5 }, { ts: 2n, value: 2.5 }]));
```

## 7. Package for Distribution

When ready to ship an XCFramework or npm package, run `plasma pack`:

```sh
plasma pack apple . --out dist/apple --zip
plasma pack web . --out dist/web
```

Next steps: read [Objects & UI Stores](../guides/objects-and-ui-stores.md), [Errors & Callbacks](../guides/errors-and-callbacks.md), and [CI ABI Checks](../guides/ci-abi-checks.md).
