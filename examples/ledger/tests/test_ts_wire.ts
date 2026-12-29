import assert from "node:assert/strict";
import {
  PLASMA_ABI_HASH,
  PlasmaWireWriter,
  PlasmaWireReader,
  enc_account_snapshot,
  dec_account_snapshot,
  dec_ledger_error,
  LedgerError,
} from "../bindings/ts/ledger.ts";

assert.ok(PLASMA_ABI_HASH !== 0n);

// Wire roundtrip of AccountSnapshot (strings, Vec<str>, Option<str>, i64)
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

// Wire decode of typed Blood fails { LedgerError }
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

console.log("PASS: TypeScript/Node PWF v1 wire codec & types verified!");
