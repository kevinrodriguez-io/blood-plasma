# TypeScript, Browser ESM & WebAssembly Target

- **Generators:** [`pkg/plasma/gen_ts.blood`](../../pkg/plasma/gen_ts.blood), [`pkg/plasma/wit.blood`](../../pkg/plasma/wit.blood)
- **Tier:** First-class (Tier 1)
- **Output layout:** `<pfx>.ts`, `<pfx>.mjs`, `package.json`, and `wit/<kebab>.wit` (when `--wit` is enabled)

## Key Features

- Zero-transpile erasable TypeScript (`.ts`) validated with `tsc --noEmit --strict` in CI, plus browser-safe `.mjs` with no top-level `node:` imports.
- Zero external WASM imports unless your contract uses `needs { Service }` (`env.plasma_cb_*` imports).
- Compact WASM32 binary size (see [Benchmarks](../../benches/RESULTS.md) for current measured sizes).
- Linear-memory scratch management via instance-scoped `blood_alloc` / `blood_free`, with trap detection via `__blood_last_trap_ptr` (see [Traps and Instance Recovery](#traps-and-instance-recovery)).
- Standard **WIT** (`.wit`) output validated by `wasm-tools component wit` in CI, plus optional WASI Preview 2 component assembly (`--component`).
- Async functions accept `{ signal?: AbortSignal }`; objects support `Symbol.dispose`.
- TSDoc `/** ... */` comments preserved from Blood source.

## Idiomatic Usage

```ts
import { readFileSync } from "node:fs";
import { LedgerModule } from "./bindings/ts/ledger.ts";

const mod = await LedgerModule.load(readFileSync("target/ledger_plasma.wasm"), { auditSink });
const total = mod.sumCandles([{ ts: 1n, open: 10.0, close: 12.5 }]);
const acct = mod.createLedger("Grace", 1000n);
const balance = acct.deposit(500n, "payroll");
```

See [`examples/ledger/tests/test_ts_wire.ts`](../../examples/ledger/tests/test_ts_wire.ts) and [`apps/pulse/web/index.html`](../../apps/pulse/web/index.html).

## Traps and Instance Recovery

On Blood `0.0.27+`, freestanding `wasm32` traps behave like WASM `panic!`s: **any single trap permanently retires the entire WASM instance**, not just the object handle that trapped. This includes explicit `assert` failures, `requires_violation`, `bounds_check`, `integer_overflow`, and malformed direct-mode calls (such as a null pointer with non-zero length). Normal `fails { E }` errors, refinement checks, and wire validation errors do **not** retire the instance. See [Blood Runtime Traps](../guides/errors-and-callbacks.md#2-blood-runtime-traps) for the full breakdown.

When a trap fires on a generated TS/JS module:

- The trapping call throws `PlasmaTrapError` (with `code`, `trapMessage`, and `line`).
- The module marks itself retired; subsequent calls, `PlasmaOwnedSlice.view()`, and `SoA` column getters fail closed with `Error("Blood Plasma WASM instance retired after trap; discard and call load() again")`.
- Teardown paths (`finally`, `using` / `[Symbol.dispose]()`, `AbortSignal` handlers on open streams/async calls, `unwatch()`, and `close()`/`dispose()`) become safe no-ops so they never mask `PlasmaTrapError` or crash Node's `EventTarget`.
- `lastTrap()` stays readable (it reads and clears the 16-byte record via `__blood_last_trap_ptr()`).

> **Note:** `using` blocks, `try`/`finally` cleanup, and `mod.exports` references stay safe to unwind, but **all** in-memory objects, watch handles, open streams, `PlasmaOwnedSlice` views, and `SoA` views created from the retired instance are lost and cannot be resumed on that instance.

### Recovery Pattern

Keep the `.wasm` bytes (`BufferSource`) in memory so recovery only re-instantiates the module instead of re-fetching it:

```ts
import { readFileSync } from "node:fs";
import { LedgerModule, PlasmaTrapError } from "./bindings/ts/ledger.ts";

const wasmBytes = readFileSync("target/ledger_plasma.wasm");
let mod = await LedgerModule.load(wasmBytes, { auditSink });

async function withRecovery<T>(fn: (m: LedgerModule) => T | Promise<T>): Promise<T> {
  const current = mod;
  try {
    return await fn(current);
  } catch (err) {
    if (
      current === mod &&
      (err instanceof PlasmaTrapError || (err instanceof Error && err.message.includes("retired after trap")))
    ) {
      mod = await LedgerModule.load(wasmBytes, { auditSink });
    }
    throw err;
  }
}
```

- **Stateless calls:** swap in the fresh `LedgerModule` and optionally retry once if the operation is idempotent (do not blindly retry non-idempotent mutations or bugs that will immediately re-trap).
- **Stateful apps & servers:** keep authoritative state in host memory/storage or rebuild objects on the new instance from your last snapshot after reloading.
- **Multi-user / untrusted-input hosts:** avoid sharing one long-lived WASM instance across unrelated tenants when a trap could wipe everyone's handles; instantiate per session/tenant or pool disposable instances, and route expected validation failures through `fails { E }` instead of traps.

## Building & Packaging

Always build `.wasm` artifacts with [`scripts/build_wasm.sh`](../../scripts/build_wasm.sh) (see [WASM32 Toolchain](../internals/wasm32-toolchain.md)):

```sh
bash scripts/build_wasm.sh ledger target/ledger_plasma.wasm --release
plasma pack web examples/ledger --out dist/web --component
```
