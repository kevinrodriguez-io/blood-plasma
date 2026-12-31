import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  ConformanceError,
  ConformanceModule,
  PLASMA_ABI_HASH,
  PlasmaTrapError,
  Priority,
  type NestedEnvelope,
  type PayloadEnum,
} from "../../bindings/ts/conformance.ts";
import { ConformanceModule as ConformanceModuleEsm } from "../../bindings/ts/conformance.mjs";

const __dirname = dirname(fileURLToPath(import.meta.url));
const wasmPath = resolve(__dirname, "../../../../target/conformance_plasma.wasm");
const wasmBytes = readFileSync(wasmPath);

function f32FromBits(u: number): number {
  const b = new ArrayBuffer(4);
  const dv = new DataView(b);
  dv.setUint32(0, u >>> 0, true);
  return dv.getFloat32(0, true);
}

function f32ToBits(f: number): number {
  const b = new ArrayBuffer(4);
  const dv = new DataView(b);
  dv.setFloat32(0, f, true);
  return dv.getUint32(0, true);
}

function f64FromBits(u: bigint): number {
  const b = new ArrayBuffer(8);
  const dv = new DataView(b);
  dv.setBigUint64(0, u, true);
  return dv.getFloat64(0, true);
}

function f64ToBits(d: number): bigint {
  const b = new ArrayBuffer(8);
  const dv = new DataView(b);
  dv.setFloat64(0, d, true);
  return dv.getBigUint64(0, true);
}

const I64_MIN = -(1n << 63n);
const I64_MAX = (1n << 63n) - 1n;
const U64_MAX = (1n << 64n) - 1n;

const mod = await ConformanceModule.load(wasmBytes);
assert.ok(PLASMA_ABI_HASH !== 0n);
assert.notEqual(BigInt.asUintN(64, (mod.exports.conformance_abi_hash as () => bigint)()), PLASMA_ABI_HASH ^ 1n);

// 1. Numeric extremes & IEEE-754 specials
assert.equal(mod.echoBool(true), true);
assert.equal(mod.echoBool(false), false);
assert.equal(mod.echoI8(-128), -128);
assert.equal(mod.echoI8(127), 127);
assert.equal(mod.echoU8(255), 255);
assert.equal(mod.echoI16(-32768), -32768);
assert.equal(mod.echoU16(65535), 65535);
assert.equal(mod.echoI32(-2147483648), -2147483648);
assert.equal(mod.echoU32(4294967295), 4294967295);
assert.equal(mod.echoI64(I64_MIN), I64_MIN);
assert.equal(mod.echoI64(I64_MAX), I64_MAX);
assert.equal(mod.echoU64(U64_MAX), U64_MAX);
assert.equal(mod.echoPriority(Priority.Critical), Priority.Critical);

assert.ok(Number.isNaN(mod.echoF32(Number.NaN)));
assert.equal(mod.echoF32(Number.POSITIVE_INFINITY), Number.POSITIVE_INFINITY);
assert.equal(mod.echoF32(Number.NEGATIVE_INFINITY), Number.NEGATIVE_INFINITY);
const neg0F32 = f32FromBits(0x80000000);
const subF32 = f32FromBits(1);
assert.equal(mod.f32Bits(neg0F32), 0x80000000);
assert.equal(mod.f32Bits(subF32), 1);
assert.equal(f32ToBits(mod.echoF32(neg0F32)), 0x80000000);

assert.ok(Number.isNaN(mod.echoF64(Number.NaN)));
assert.equal(mod.echoF64(Number.POSITIVE_INFINITY), Number.POSITIVE_INFINITY);
assert.equal(mod.echoF64(Number.NEGATIVE_INFINITY), Number.NEGATIVE_INFINITY);
const neg0F64 = f64FromBits(0x8000000000000000n);
const subF64 = f64FromBits(1n);
assert.equal(mod.f64Bits(neg0F64), 0x8000000000000000n);
assert.equal(mod.f64Bits(subF64), 1n);
assert.equal(f64ToBits(mod.echoF64(neg0F64)), 0x8000000000000000n);

// Tier 1 Blittable POD (sret + struct ptr) + nested @align(16) slice + multi-slice
const ex = {
  vI8: -128,
  vU8: 255,
  vI16: -32768,
  vU16: 65535,
  vI32: -2147483648,
  vU32: 4294967295,
  vI64: I64_MIN,
  vU64: U64_MAX,
  vF32: neg0F32,
  vF64: subF64,
  priority: Priority.High,
};
const ex2 = mod.echoExtremes(ex);
assert.equal(ex2.vI8, -128);
assert.equal(ex2.vU8, 255);
assert.equal(ex2.vI16, -32768);
assert.equal(ex2.vU16, 65535);
assert.equal(ex2.vI32, -2147483648);
assert.equal(ex2.vU32, 4294967295);
assert.equal(ex2.vI64, I64_MIN);
assert.equal(ex2.vU64, U64_MAX);
assert.equal(f32ToBits(ex2.vF32), 0x80000000);
assert.equal(f64ToBits(ex2.vF64), 1n);
assert.equal(ex2.priority, Priority.High);

assert.ok(
  Math.abs(
    mod.sumOuterPadded([
      { tag: 3, inner: { id: 1n, weight: 10.5 } },
      { tag: 7, inner: { id: 2n, weight: 20.25 } },
    ]) - 40.75,
  ) < 1e-12,
);
assert.ok(Math.abs(mod.dotF64Slices([1, 2, 3], [4, 5, 6]) - 32.0) < 1e-12);

// 2. Unicode + NUL-bearing bytes + 70 KiB spill
assert.equal(mod.echoStr(""), "");
const uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\u0301 血液プラズマ";
assert.equal(mod.echoStr(uni), uni);
assert.equal(mod.strByteLen(uni), BigInt(new TextEncoder().encode(uni).length));

const nulBytes = new Uint8Array([0, 65, 0, 255, 0, 127, 0]);
assert.deepEqual(mod.echoBytes(nulBytes), nulBytes);

const spill = mod.makeSpillStr(70000, "T".charCodeAt(0));
assert.equal(spill.length, 70000);
assert.equal(spill[0], "T");
assert.equal(spill[69999], "T");
assert.equal(mod.echoStr(spill), spill);

// 3. Deeply nested Option<Vec<Map<str, PayloadEnum>>> & typed errors
const emptyOut = mod.echoEnvelope({ data: null, memo: null, flag: false });
assert.deepEqual(emptyOut, { data: null, memo: null, flag: false });

const m = new Map<string, PayloadEnum>([
  ["empty", { tag: "Empty" }],
  ["pair", { tag: "IntPair", lo: I64_MIN, hi: U64_MAX }],
  ["flt", { tag: "FloatSpecial", f32v: Number.NaN, f64v: neg0F64 }],
  ["blob", { tag: "TextBlob", text: uni, bytes: nulBytes }],
  [
    "nested",
    {
      tag: "Nested",
      leaf: { label: `ts:${uni}`, weight: -3.5, raw: nulBytes },
      priority: Priority.Critical,
    },
  ],
]);
const env: NestedEnvelope = { data: [m], memo: uni, flag: true };
const envOut = mod.echoEnvelope(env);
assert.equal(envOut.flag, true);
assert.equal(envOut.memo, uni);
assert.ok(envOut.data !== null && envOut.data.length === 1);
const rm = envOut.data[0];
assert.deepEqual(rm.get("empty"), { tag: "Empty" });
assert.deepEqual(rm.get("pair"), { tag: "IntPair", lo: I64_MIN, hi: U64_MAX });
const rflt = rm.get("flt");
assert.ok(rflt && rflt.tag === "FloatSpecial" && Number.isNaN(rflt.f32v) && f64ToBits(rflt.f64v) === 0x8000000000000000n);
assert.deepEqual(rm.get("blob"), { tag: "TextBlob", text: uni, bytes: nulBytes });
assert.deepEqual(rm.get("nested"), {
  tag: "Nested",
  leaf: { label: `ts:${uni}`, weight: -3.5, raw: nulBytes },
  priority: Priority.Critical,
});

assert.equal(mod.validateKey("ts", 8n), "ts=8");
assert.throws(() => mod.validateKey("", 1n), (e: unknown) => e instanceof ConformanceError && e.detail.kind === "EmptyKey");
assert.throws(
  () => mod.validateKey("k", -5n),
  (e: unknown) => e instanceof ConformanceError && e.detail.kind === "NegativeInput" && e.detail.value === -5n,
);
assert.throws(
  () => mod.validateKey("k", 2000000n),
  (e: unknown) => e instanceof ConformanceError && e.detail.kind === "Overflow",
);

// 4. Object lifecycle: double-close, use-after-close, leak check
const ctr = mod.createStressCounter("ts", 10n);
for (let i = 0; i < 500; i++) ctr.add(1n);
assert.equal(ctr.value(), 510n);
assert.equal(ctr.label(), "ts:510");
assert.equal(ctr.appendNote(uni), 1n);
assert.deepEqual(ctr.notes(), [uni]);

ctr.close();
ctr.close(); // double-close safe
assert.throws(() => ctr.label(), /Plasma FFI error 2/);

for (let i = 0; i < 500; i++) {
  const tmp = mod.createStressCounter("leak", BigInt(i));
  assert.equal(tmp.add(1n), BigInt(i + 1));
  tmp.close();
}

// 5. WASM trap propagation (Blood Plasma trap firewall -> PlasmaTrapError)
// On Blood 0.0.27+, a freestanding wasm32 trap retires the instance; verify fail-closed re-entry
// and recovery on a fresh instance.
assert.equal(mod.triggerTrapWire(0, "ok"), "ok:ok");
assert.throws(
  () => mod.triggerTrapWire(1, "boom"),
  (err: unknown) => err instanceof PlasmaTrapError && err.code !== 0,
);
assert.throws(() => mod.triggerTrapWire(0, "retired"), /retired after trap/);
const recoveredMod = await ConformanceModule.load(wasmBytes);
assert.equal(recoveredMod.triggerTrapWire(0, "recovered"), "ok:recovered");

// 6. Browser ESM (`conformance.mjs`) smoke verification on live WASM32
const esmMod = await ConformanceModuleEsm.load(wasmBytes);
assert.equal(esmMod.echoI64(I64_MIN), I64_MIN);
assert.equal(esmMod.echoStr(uni), uni);
assert.equal(esmMod.makeSpillStr(70000, 69).length, 70000);
assert.ok(Math.abs(esmMod.dotF64Slices([1, 2, 3], [4, 5, 6]) - 32.0) < 1e-12);

console.log("PASS: TypeScript + Browser ESM (Node WASM32) universal conformance suite!");
