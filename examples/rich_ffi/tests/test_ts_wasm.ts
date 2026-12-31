import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  RichModule,
  Port,
  Ratio,
  Severity,
  IoErrOrParseErr,
  PlasmaWireReader,
  PlasmaWireWriter,
  dec_expr,
  createEventRecord,
} from "../bindings/ts/rich.ts";

const wasmPath = resolve(import.meta.dirname, "../../../target/rich_plasma.wasm");
const wasmBytes = readFileSync(wasmPath);

// 0. Zero WASM imports proof!
const compiled = await WebAssembly.compile(wasmBytes);
assert.equal(WebAssembly.Module.imports(compiled).length, 0, "rich_plasma.wasm must have ZERO imports");

const mod = await RichModule.load(wasmBytes);

// 1. Refinement validation
assert.throws(() => new Port(0), RangeError);
assert.throws(() => new Ratio(1.25), RangeError);
assert.equal(mod.echoPort(new Port(8443)), 8443);

// 2. EventRecord via createEventRecord with defaults omitted + default deltaMs=50
const uuid = "01020304-0506-0708-090a-0b0c0d0e0f10";
const ts = new Date("2026-05-01T12:30:45.123Z");
const ev = createEventRecord({
  id: uuid,
  endpoint: new URL("https://blood-lang.org/wasm"),
  latency: 120,
  recordedAt: ts,
  monotonic: 100_000n,
  coord: [-55n, "edge-1"],
  nested: new Map([["a", [1n, null, 7n]]]),
});
assert.equal(ev.port.value, 8080);
assert.equal(ev.ratio.value, 0.5);
assert.equal(ev.severity, Severity.Info);
assert.equal(ev.note, null);
assert.equal(ev.enabled, true);
ev.tags.add("wasm");
ev.tags.add("zero-copy");

const rt = mod.roundtripEvent(ev); // default deltaMs = 50
assert.equal(rt.id, uuid);
assert.equal(rt.endpoint.href, "https://blood-lang.org/wasm");
assert.equal(rt.latency, 170);
assert.equal(rt.recordedAt.getTime(), ts.getTime());
assert.equal(rt.monotonic, 100_001n);
assert.deepEqual(rt.coord, [-55n, "edge-1"]);
assert.deepEqual(rt.nested.get("a"), [1n, null, 7n]);
assert.ok(rt.tags.has("wasm") && rt.tags.has("zero-copy"));

// 3. Recursive Expr + default scale=1
const tree = {
  tag: "Add" as const,
  left: { tag: "Lit" as const, v0: 25n },
  right: { tag: "Neg" as const, inner: { tag: "Lit" as const, v0: 9n } },
};
assert.equal(mod.evalExpr(tree), 16n);
assert.equal(mod.evalExpr(tree, 3n), 48n);
const negTree = mod.negateExpr(tree);
assert.equal(mod.evalExpr(negTree), -16n);

// 4. Multi-error union + default port=Port(443)
assert.equal(mod.parseAndConnect("wasmhost"), "connected:wasmhost:443");
assert.equal(mod.parseAndConnect("wasmhost", new Port(9000)), "connected:wasmhost:9000");
assert.throws(
  () => mod.parseAndConnect(""),
  (e: unknown) => e instanceof IoErrOrParseErr && e.detail.kind === "ParseErr" && e.detail.error.detail.kind === "Empty"
);
assert.throws(
  () => mod.parseAndConnect("bad_syntax"),
  (e: unknown) => e instanceof IoErrOrParseErr && e.detail.kind === "ParseErr" && e.detail.error.detail.kind === "Invalid" && e.detail.error.detail.line === 7
);
assert.throws(
  () => mod.parseAndConnect("bad_io"),
  (e: unknown) => e instanceof IoErrOrParseErr && e.detail.kind === "IoErr" && e.detail.error.detail.kind === "Invalid" && e.detail.error.detail.detail === "peer reset"
);
assert.throws(
  () => mod.parseAndConnect("closed"),
  (e: unknown) => e instanceof IoErrOrParseErr && e.detail.kind === "IoErr" && e.detail.error.detail.kind === "Closed"
);

// 5. Zero-copy OwnedSlice -> LIVE TypedArray over WASM memory.buffer!
{
  using ramp = mod.makeF64Ramp(); // default n = 4
  assert.equal(ramp.length, 4);
  const v = ramp.view();
  assert.equal(v.buffer, mod.exports.memory.buffer, "OwnedSlice must be a zero-copy view over WASM linear memory!");
  assert.equal(v[0], 0.0);
  assert.equal(v[3], 4.5);
}
{
  using pat = mod.makeU8Pattern(); // default n = 8
  assert.equal(pat.length, 8);
  const pv = pat.view();
  assert.equal(pv.buffer, mod.exports.memory.buffer);
  assert.equal(pv[5], 15);
}

// 6. Zero-copy Particle.SoA -> LIVE TypedArrays over WASM memory.buffer + zero-copy SoAView fast path!
{
  using batch = mod.makeParticles(); // default count = 4
  assert.equal(batch.length, 4);
  assert.equal(batch.x.buffer, mod.exports.memory.buffer, "ParticleSoA.x must alias WASM memory.buffer directly!");
  assert.equal(batch.y.buffer, mod.exports.memory.buffer);
  assert.equal(batch.mass.buffer, mod.exports.memory.buffer);
  assert.equal(batch.x[3], 7.0);
  assert.equal(batch.y[1], -2.5);
  assert.equal(batch.mass[2], 3.0);
  const snap = batch.copy();
  assert.notEqual(snap.x.buffer, mod.exports.memory.buffer, "copy() must return a detached buffer");
  assert.equal(snap.x[3], 7.0);
  const wsum = mod.weightedXSum({ x: batch.x, y: batch.y, mass: batch.mass });
  assert.ok(Math.abs(wsum - 50.0) < 1e-9);
}

// 7. Empty OwnedSlice/SoA + mismatched SoAView length throws RangeError
{
  using emptyRamp = mod.makeF64Ramp(0);
  assert.equal(emptyRamp.length, 0);
  assert.equal(emptyRamp.view().length, 0);
  using emptyParts = mod.makeParticles(0);
  assert.equal(emptyParts.length, 0);
  assert.throws(() => mod.weightedXSum({ x: [1, 2], y: [1], mass: [1, 1] }), RangeError);
}

// 8. Non-scalar OwnedSlice<Vec2>, Entity.SoA (nested Vec2 byte-scaled + Severity), and multi-param blittable Record packing!
{
  using vecs = mod.makeVec2Slice(3);
  assert.equal(vecs.length, 3);
  const raw = vecs.view();
  assert.equal(raw.byteLength, 3 * 16, "OwnedSlice<Vec2> must scale byte length by sizeof(Vec2)=16");
  const dv = new DataView(raw.buffer, raw.byteOffset, raw.byteLength);
  assert.equal(dv.getFloat64(2 * 16, true), 3.0);
  assert.equal(dv.getFloat64(2 * 16 + 8, true), -4.0);

  using ents = mod.makeEntities(3);
  assert.equal(ents.length, 3);
  assert.equal(ents.pos.byteLength, 3 * 16, "EntitySoA.pos must scale byte length by sizeof(Vec2)=16");
  assert.equal(ents.severity[0], Severity.Info);
  assert.equal(ents.severity[1], Severity.Warn);
  assert.equal(ents.severity[2], Severity.Fatal);
  assert.equal(ents.id[2], 102);

  // High #1 proof: passing `ents.pos` (zero-copy Uint8Array over WASM memory.buffer) DIRECTLY into sumActiveEntityX!
  const esumDirect = mod.sumActiveEntityX({
    pos: ents.pos,
    severity: ents.severity,
    id: ents.id,
  });
  assert.ok(Math.abs(esumDirect - 12.0) < 1e-9, `expected 12.0 from direct ents.pos, got ${esumDirect}`);

  // Issue #20 regression: multi-column SoAView where an earlier/later large column forces memory.grow()
  // while another column aliases WASM memory.buffer (aligned TypedArray AND unaligned Uint8Array)!
  {
    const gn = 40_000;
    const growPtr = mod.exports.blood_alloc(gn * 16 + 1, 16) >>> 0;
    assert.ok(growPtr !== 0);
    const unalignedPos = new Uint8Array(mod.exports.memory.buffer, growPtr + 1, gn * 16);
    unalignedPos.fill(0);
    const pdv = new DataView(unalignedPos.buffer, unalignedPos.byteOffset, unalignedPos.byteLength);
    pdv.setFloat64(2 * 16, 42.0, true);
    const gSev = new Uint32Array(gn);
    gSev.fill(Severity.Fatal);
    gSev[2] = Severity.Info;
    const gId = new Uint32Array(gn);
    const beforeBuf1 = mod.exports.memory.buffer;
    const gSum1 = mod.sumActiveEntityX({ pos: unalignedPos, severity: gSev, id: gId });
    assert.ok(Math.abs(gSum1 - 42.0) < 1e-9, `expected 42.0 after growth, got ${gSum1}`);
    assert.notEqual(mod.exports.memory.buffer, beforeBuf1, "expected blood_alloc to trigger memory.grow() (unaligned pos)");
    mod.exports.blood_free(growPtr, gn * 16 + 1);

    const gn2 = 120_000;
    const massPtr = mod.exports.blood_alloc(gn2 * 4, 16) >>> 0;
    assert.ok(massPtr !== 0);
    const alignedMass = new Float32Array(mod.exports.memory.buffer, massPtr, gn2);
    alignedMass.fill(0);
    alignedMass[5] = 3.0;
    const bigX = new Float64Array(gn2);
    bigX[5] = 7.0;
    const bigY = new Float64Array(gn2);
    const beforeBuf2 = mod.exports.memory.buffer;
    const gSum2 = mod.weightedXSum({ x: bigX, y: bigY, mass: alignedMass });
    assert.ok(Math.abs(gSum2 - 21.0) < 1e-9, `expected 21.0 after growth, got ${gSum2}`);
    assert.notEqual(mod.exports.memory.buffer, beforeBuf2, "expected blood_alloc to trigger memory.grow() (aligned mass)");
    mod.exports.blood_free(massPtr, gn2 * 4);
  }

  // Also test detached Uint8Array copy and plain JS Vec2[] array
  const esumCopy = mod.sumActiveEntityX(ents.copy());
  assert.ok(Math.abs(esumCopy - 12.0) < 1e-9);
  const esumArr = mod.sumActiveEntityX({
    pos: [{ x: 1, y: 0 }, { x: 11, y: 2 }, { x: 21, y: 4 }],
    severity: ents.severity,
    id: ents.id,
  });
  assert.ok(Math.abs(esumArr - 12.0) < 1e-9);

  // High #1 proof: wrong TypedArray / DataView / unaligned byteLength MUST throw TypeError/RangeError (no OOB!)
  assert.throws(
    () => mod.weightedXSum({ x: new Uint8Array(2) as unknown as Float64Array, y: new Float64Array(2), mass: new Float32Array(2) }),
    TypeError
  );
  assert.throws(
    () => mod.weightedXSum({ x: new DataView(new ArrayBuffer(16)) as unknown as Float64Array, y: new Float64Array(2), mass: new Float32Array(2) }),
    TypeError
  );
  assert.throws(
    () => mod.sumActiveEntityX({ pos: new Uint8Array(7), severity: new Uint32Array(1), id: new Uint32Array(1) }),
    RangeError
  );

  // Critical #4 regression proof: multi-param blittable Record + Slice packing on WASM32!
  const scaled = mod.scaleVec2AndSum({ x: 3.0, y: 4.0 }, [10.0, 20.0]);
  assert.ok(Math.abs(scaled - 37.0) < 1e-9);
}

// 9. Strict canonical UUID regex, pre-1970 negative Timestamp, i64 bounds on Duration/Timestamp, and max wire depth > 64!
{
  const w = new PlasmaWireWriter();
  assert.throws(() => w.writeUuid("zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz"), RangeError);
  assert.throws(() => w.writeUuid("0-1-2-3-456789abcdef0123456789abcdef"), RangeError);
  assert.throws(() => w.writeDuration(1e16), RangeError);
  assert.throws(() => w.writeTimestamp(new Date(8.64e15)), RangeError);
  const pre1970 = new Date(-1500);
  const evPre = createEventRecord({
    id: uuid,
    endpoint: new URL("https://blood-lang.org/pre1970"),
    latency: 5,
    recordedAt: pre1970,
    monotonic: 1n,
    coord: [0n, "pre"],
    nested: new Map(),
  });
  assert.equal(mod.roundtripEvent(evPre, 0n).recordedAt.getTime(), pre1970.getTime());
  assert.throws(() => mod.roundtripEvent({ ...evPre, latency: Number.NaN }, 0n), RangeError);

  const dw = new PlasmaWireWriter();
  for (let i = 0; i < 70; i++) dw.writeU32(1);
  dw.writeU32(0);
  dw.writeI64(42n);
  assert.throws(() => dec_expr(new PlasmaWireReader(dw.finish())), /depth/i);
}

// 10. Blood 0.0.27+ WASM32 trap retirement: OwnedSlice/SoA views fail closed, close()/using stay safe no-ops
{
  const tm = await RichModule.load(wasmBytes);
  const ramp = tm.makeF64Ramp(4);
  const parts = tm.makeParticles(4);
  assert.throws(
    () => {
      using scopedRamp = tm.makeF64Ramp(2);
      using scopedParts = tm.makeParticles(2);
      try {
        tm._callWasm(() => (tm.exports.rich_weighted_x_sum as (...a: unknown[]) => number)(0, 2, 0, 1, 0, 2));
      } finally {
        assert.throws(() => ramp.view(), /retired after trap/);
        assert.throws(() => parts.x, /retired after trap/);
        assert.throws(() => scopedRamp.view(), /retired after trap/);
        assert.throws(() => scopedParts.x, /retired after trap/);
        ramp.close();
        parts.close();
      }
    },
    (e: unknown) => e instanceof Error && e.name === "PlasmaTrapError",
  );
}

console.log("PASS: TypeScript WASM32 Issue #6 live test (0 imports, live memory.buffer OwnedSlice & non-scalar std.SoA, Record packing, UUID/Timestamp/depth guards)!");
