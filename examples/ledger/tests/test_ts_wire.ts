import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import {
  PLASMA_ABI_HASH,
  PlasmaWireWriter,
  PlasmaWireReader,
  enc_account_snapshot,
  dec_account_snapshot,
  dec_ledger_error,
  LedgerError,
  LedgerModule,
  PlasmaTrapError,
  type AuditSink,
} from "../bindings/ts/ledger.ts";
import { LedgerModule as LedgerModuleEsm, PlasmaTrapError as PlasmaTrapErrorEsm } from "../bindings/ts/ledger.mjs";

const __dirname = dirname(fileURLToPath(import.meta.url));
const wasmPath = resolve(__dirname, "../../../target/ledger_plasma.wasm");

assert.ok(PLASMA_ABI_HASH !== 0n);

// 1. Wire roundtrip of AccountSnapshot (strings, Vec<str>, Option<str>, i64)
const w = new PlasmaWireWriter();
enc_account_snapshot(w, {
  owner: "Grace",
  balanceCents: 1300n,
  notes: ["payroll", "coffee"],
  lastMemo: "coffee",
});
const snap = dec_account_snapshot(new PlasmaWireReader(w.finish()));
assert.deepEqual(snap, {
  owner: "Grace",
  balanceCents: 1300n,
  notes: ["payroll", "coffee"],
  lastMemo: "coffee",
});

// 2. Wire decode of typed Blood fails { LedgerError }
const ew = new PlasmaWireWriter();
ew.writeU32(0); // InsufficientFunds tag
ew.writeI64(1300n);
ew.writeI64(5000n);
const err = dec_ledger_error(new PlasmaWireReader(ew.finish()));
assert.ok(err instanceof LedgerError);
assert.deepEqual(err.detail, {
  kind: "InsufficientFunds",
  available: 1300n,
  requested: 5000n,
});

// 3. LIVE WASM32 execution of Blood `ledger_plasma.wasm` with bidirectional JS services!
const wasmBytes = readFileSync(wasmPath);

let feeCalls = 0;
let txCalls = 0;
let throwFeeNext = false;
let failNext = false;
let crashNext = false;
let bigReply = false;
let reentrantTarget: { depositAudited(a: bigint, m: string, s?: AuditSink): string } | null = null;
let sawReentrant = false;

const auditSink: AuditSink = {
  feeOverride(amountCents: bigint): bigint {
    feeCalls++;
    if (throwFeeNext) {
      throwFeeNext = false;
      throw new Error("standalone direct cb boom");
    }
    return amountCents / 20n; // 5%
  },
  onTx(owner: string, deltaCents: bigint): string {
    txCalls++;
    if (reentrantTarget !== null) {
      const t = reentrantTarget;
      reentrantTarget = null;
      try {
        t.depositAudited(1n, "nested", auditSink);
      } catch (e) {
        if (e instanceof Error && e.message.includes("4")) {
          sawReentrant = true;
        }
      }
    }
    if (crashNext) {
      throw new RangeError("unexpected js callback bug");
    }
    if (failNext) {
      throw new LedgerError({
        kind: "InsufficientFunds",
        available: 55n,
        requested: deltaCents,
      });
    }
    if (bigReply) {
      return "W".repeat(5200);
    }
    return `wasm:${owner}:${deltaCents}`;
  },
};

const mod = await LedgerModule.load(wasmBytes, { auditSink });
assert.equal(mod.addCents(150n, 275n), 425n);
assert.equal(mod.feeBps(10_000n, 25), 25n);
assert.equal(
  mod.sumCandles([
    { ts: 1n, open: 10.0, close: 12.5 },
    { ts: 2n, open: 12.5, close: 15.0 },
  ]),
  5.0,
);
assert.equal(mod.greetOwner("WASM32"), "Blood Plasma welcomes WASM32!");

// Bidirectional WASM32 -> JS env.plasma_cb_* -> Blood WASM32 roundtrip (using default service)
assert.equal(mod.auditedTransfer("Grace", 1000n), "wasm:Grace:950|net=950|fee=50");
assert.equal(feeCalls, 1);
assert.equal(txCalls, 1);

// Per-call service override
const customOut = mod.auditedTransfer("Grace", 1000n, {
  feeOverride: () => 1n,
  onTx: (o, d) => `override:${o}:${d}`,
});
assert.equal(customOut, "override:Grace:999|net=999|fee=1");

// Typed LedgerError propagation JS -> Blood WASM32 -> JS
failNext = true;
assert.throws(
  () => mod.auditedTransfer("Grace", 1000n),
  (e: unknown) =>
    e instanceof LedgerError &&
    e.detail.kind === "InsufficientFunds" &&
    e.detail.available === 55n &&
    e.detail.requested === 950n,
);
failNext = false;

// Reverse spill (> 4 KiB) across WASM32 linear memory via ledger_buf_create
bigReply = true;
const bigXfer = mod.auditedTransfer("Grace", 1000n);
assert.ok(bigXfer.length > 5200 && bigXfer.endsWith("|net=950|fee=50"));
bigReply = false;

// Stateful Ledger handle + audited deposit + rollback + STATUS_REENTRANT (4) in WASM32
const acct = mod.createLedger("Grace", 1000n);
assert.equal(acct.balance(), 1000n);
assert.equal(acct.deposit(500n, "payroll"), 1500n);
assert.equal(acct.withdraw(200n, "coffee"), 1300n);

failNext = true;
assert.throws(() => acct.depositAudited(600n, "rejected"), LedgerError);
assert.equal(acct.balance(), 1300n);
failNext = false;

reentrantTarget = acct;
const depRes = acct.depositAudited(300n, "wasm-audit");
assert.ok(sawReentrant, "Expected STATUS_REENTRANT (4) on nested WASM32 callback");
assert.equal(depRes, "wasm:Grace:300|bal=1600");
assert.equal(acct.balance(), 1600n);

const bigReport = acct.largeReport(300);
assert.ok(bigReport.length > 6000 && bigReport.includes("[299] owner=Grace balance=1600"));

// Unexpected non-contract JS exception in WASM32 callback -> clean STATUS_CALLBACK_FAILED (5) with handle restoration!
crashNext = true;
assert.throws(() => mod.auditedTransfer("Grace", 1000n), /Plasma FFI error 5/);
assert.throws(() => acct.depositAudited(999n, "crash"), /Plasma FFI error 5/);
assert.equal(acct.balance(), 1600n);
crashNext = false;
assert.equal(acct.depositAudited(100n, "after-crash"), "wasm:Grace:100|bal=1700");
assert.equal(acct.balance(), 1700n);
assert.equal(mod.auditedTransfer("Grace", 1000n), "wasm:Grace:950|net=950|fee=50");

// 4. Async, AbortSignal cancellation, push streams, and Observable watch on LIVE WASM32!
assert.equal(await mod.fetchQuoteAsync("BTC", 0n), "QUOTE:BTC@0ms");
await assert.rejects(
  () => mod.fetchQuoteAsync("", 0n),
  (e: unknown) => e instanceof LedgerError && e.detail.kind === "InvalidAmount",
);

const ac = new AbortController();
ac.abort();
await assert.rejects(
  () => mod.fetchQuoteAsync("BTC", 0n, { signal: ac.signal }),
  (e: unknown) => e instanceof Error && e.name === "AbortError",
);

// Synchronous abort right after calling async fn (before microtask resumes) aborts cleanly without executing/leaking
const lateAc = new AbortController();
const pendingQuote = mod.fetchQuoteAsync("BTC", 0n, { signal: lateAc.signal });
lateAc.abort();
await assert.rejects(
  () => pendingQuote,
  (e: unknown) => e instanceof Error && e.name === "AbortError",
);

// WASM32 inline overflow test: count=10 > capacity=2 must deliver ALL 10 items in exact FIFO order without truncation!
const ticks: Array<{ ts: bigint; open: number; close: number }> = [];
for await (const c of mod.streamTicks("BTC", 10, 0n, { capacity: 2 })) {
  ticks.push(c);
}
assert.equal(ticks.length, 10);
assert.equal(ticks[0].ts, 1n);
assert.equal(ticks[9].ts, 10n);

const streamAc = new AbortController();
const partialTicks: Array<{ ts: bigint }> = [];
await assert.rejects(async () => {
  for await (const c of mod.streamTicks("BTC", 5, 0n, { signal: streamAc.signal, capacity: 8 })) {
    partialTicks.push(c);
    if (partialTicks.length === 2) streamAc.abort();
  }
}, (e: unknown) => e instanceof Error && e.name === "AbortError");
assert.equal(partialTicks.length, 2);

const wh = acct.watch();
assert.ok(wh !== 0n);
assert.equal(acct.watchTryNext(wh), 0n);
assert.equal(acct.deposit(50n, "wasm-watch"), 1750n);
assert.ok(acct.watchTryNext(wh) > 0n);
acct.unwatch(wh);

// 4b. Intentional Blood traps in WASM32 surface as catchable PlasmaTrapError via __blood_last_trap_ptr.
// On Blood 0.0.27+, a freestanding wasm32 trap retires that instance; verify each trap on a fresh
// instance, confirm finally cleanup does not mask PlasmaTrapError, and confirm re-entry fails closed.
const loadTrapMod = () =>
  LedgerModule.load(wasmBytes, {
    auditSink: {
      feeOverride: (a: bigint) => a / 10n,
      onTx: (o: string, d: bigint) => `trap:${o}:${d}`,
    },
  });

{
  const tm = await loadTrapMod();
  assert.throws(
    () => tm.addCents(0x7fffffffffffffffn, 1n),
    (e: unknown) =>
      e instanceof PlasmaTrapError &&
      e.code === 1 &&
      e.trapMessage.includes("integer_overflow"),
  );
  assert.equal(tm.lastTrap(), null);
  assert.throws(() => tm.checkedPositive(23n), /retired after trap/);
}
{
  const tm = await loadTrapMod();
  assert.throws(
    () => tm.checkedPositive(0n),
    (e: unknown) =>
      e instanceof PlasmaTrapError &&
      e.code === 5 &&
      e.trapMessage.includes("requires_violation"),
  );
  assert.throws(() => tm.addCents(1n, 2n), /retired after trap/);
}
{
  const tm = await loadTrapMod();
  const ta = tm.createLedger("TrapAcct", 100n);
  ta.deposit(10n, "payroll");
  assert.equal(ta.noteAt(0n), "payroll");
  assert.throws(
    () => ta.noteAt(999n),
    (e: unknown) =>
      e instanceof PlasmaTrapError &&
      e.code === 4 &&
      e.trapMessage.includes("bounds_check"),
  );
  assert.throws(() => ta.noteAt(0n), /retired after trap/);
  ta.close(); // no-op on retired instance (must not throw)
}

// Async and stream producer traps on WASM32 surface as catchable PlasmaTrapError
{
  const tm = await loadTrapMod();
  await assert.rejects(
    () => tm.fetchQuoteAsync("__TRAP__", 0n),
    (e: unknown) =>
      e instanceof PlasmaTrapError &&
      e.code === 1 &&
      e.trapMessage.includes("integer_overflow"),
  );
}
{
  const tm = await loadTrapMod();
  const ac = new AbortController();
  await assert.rejects(
    async () => {
      for await (const _c of tm.streamTicks("__TRAP__", 2, 0n, { capacity: 4, signal: ac.signal })) {
        // drains until trap
      }
    },
    (e: unknown) =>
      e instanceof PlasmaTrapError &&
      e.code === 1 &&
      e.trapMessage.includes("integer_overflow"),
  );
  ac.abort(); // must not crash Node EventTarget or throw unreachable
}
// Open stream with active AbortSignal: trap retires instance, abort() & gen.return() stay safe no-ops
{
  const tm = await loadTrapMod();
  const ac = new AbortController();
  const gen = tm.streamTicks("OPEN", 5, 0n, { capacity: 8, signal: ac.signal });
  const first = await gen.next();
  assert.equal(first.done, false);
  assert.throws(
    () => tm.addCents(0x7fffffffffffffffn, 1n),
    (e: unknown) =>
      e instanceof PlasmaTrapError &&
      e.code === 1 &&
      e.trapMessage.includes("integer_overflow"),
  );
  ac.abort();
  assert.equal((await gen.return(undefined)).done, true);
}

// Mutating service-method trap retires the WASM instance; unwatch/close in finally stay safe no-ops
{
  const tm = await loadTrapMod();
  const doomed = tm.createLedger("DoomedSvc", 100n);
  const wh = doomed.watch();
  assert.throws(
    () => {
      try {
        doomed.depositAudited(0x7fffffffffffffffn, "ov");
      } finally {
        doomed.unwatch(wh);
        doomed.close();
      }
    },
    (e: unknown) =>
      e instanceof PlasmaTrapError &&
      e.code === 1 &&
      e.trapMessage.includes("integer_overflow"),
  );
  assert.throws(() => doomed.noteAt(0n), /retired after trap/);
}

// 4c. Issue #18 regression: standalone Direct-callback throw must NOT leak _directCbThrown to poison an unrelated object method error
const fresh18 = mod.createLedger("Fresh18", 100n);
throwFeeNext = true;
assert.throws(() => mod.auditedTransfer("StandaloneThrow", 200n), /standalone direct cb boom/);
assert.equal((mod as unknown as { _directCbThrown: boolean })._directCbThrown, false);
failNext = true;
assert.throws(
  () => fresh18.depositAudited(10n, "unrelated-err"),
  (e: unknown) => e instanceof LedgerError && e.detail.kind === "InsufficientFunds",
);
failNext = false;
assert.equal(fresh18.balance(), 100n, "object handle must NOT be poisoned after standalone direct callback throw");

// 4d. Issue #20 regression: callWire with memory.buffer-backed input that forces memory.grow()
{
  const gw = new PlasmaWireWriter();
  gw.writeI64(25n);
  gw.writeStr("g".repeat(131_072));
  const payload = gw.finish();
  const aliasPtr = mod.exports.blood_alloc(payload.length, 16) >>> 0;
  assert.ok(aliasPtr !== 0);
  new Uint8Array(mod.exports.memory.buffer, aliasPtr, payload.length).set(payload);
  const aliasInput = new Uint8Array(mod.exports.memory.buffer, aliasPtr, payload.length);
  const beforeBuf = mod.exports.memory.buffer;
  const out = mod.callWire("ledger_ledger_deposit", aliasInput, fresh18.handle);
  const rr = new PlasmaWireReader(out);
  assert.equal(rr.readU8(), 0);
  assert.equal(rr.readI64(), 125n);
  assert.notEqual(mod.exports.memory.buffer, beforeBuf, "expected blood_alloc to trigger memory.grow()");
  mod.exports.blood_free(aliasPtr, payload.length);
}
fresh18.close();

acct.close();

// 5. Verify zero-bundler Browser ESM (`ledger.mjs`) executes live WASM32 bidirectional services + async + streams + traps!
const esmMod = await LedgerModuleEsm.load(wasmBytes, {
  auditSink: {
    feeOverride: (a: bigint) => a / 10n,
    onTx: (o: string, d: bigint) => `esm:${o}:${d}`,
  },
});
assert.equal(esmMod.auditedTransfer("Browser", 500n), "esm:Browser:450|net=450|fee=50");
assert.equal(await esmMod.fetchQuoteAsync("ESM", 0n), "QUOTE:ESM@0ms");
const esmTicks = [];
for await (const c of esmMod.streamTicks("ESM", 3, 0n, { capacity: 8 })) {
  esmTicks.push(c);
}
assert.equal(esmTicks.length, 3);
assert.throws(
  () => esmMod.addCents(0x7fffffffffffffffn, 1n),
  (e: unknown) =>
    e instanceof PlasmaTrapErrorEsm &&
    e.code === 1 &&
    e.trapMessage.includes("integer_overflow"),
);

console.log(
  "PASS: TypeScript + Browser ESM live WASM32 test (with services, async/AbortSignal, push streams, watch & trap firewall)!",
);
