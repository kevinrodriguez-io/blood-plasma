# TypeScript, Browser ESM & WebAssembly Target

- **Generators:** [`pkg/plasma/gen_ts.blood`](../../pkg/plasma/gen_ts.blood), [`pkg/plasma/wit.blood`](../../pkg/plasma/wit.blood)
- **Tier:** First-class (Tier 1)
- **Output layout:** `<pfx>.ts`, `<pfx>.mjs`, `package.json`, and `wit/<kebab>.wit` (when `--wit` is enabled)

## Key Features

- Zero-transpile erasable TypeScript (`.ts`) validated with `tsc --noEmit --strict` in CI, plus browser-safe `.mjs` with no top-level `node:` imports.
- Zero external WASM imports unless your contract uses `needs { Service }` (`env.plasma_cb_*` imports).
- Compact WASM32 binary size (see [Benchmarks](../../benches/RESULTS.md) for current measured sizes).
- Linear-memory scratch management via instance-scoped `blood_alloc` / `blood_free`, with trap detection via `__blood_last_trap_ptr`. After a trap on Blood `0.0.27+`, the freestanding `wasm32` instance is retired: `PlasmaTrapError` is raised without masking cleanup errors, subsequent calls fail closed, and callers should discard the instance and call `load()` again.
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

## Building & Packaging

Always build `.wasm` artifacts with [`scripts/build_wasm.sh`](../../scripts/build_wasm.sh) (see [WASM32 Toolchain](../internals/wasm32-toolchain.md)):

```sh
bash scripts/build_wasm.sh ledger target/ledger_plasma.wasm --release
plasma pack web examples/ledger --out dist/web --component
```
