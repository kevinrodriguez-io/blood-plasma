import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  RichModule,
  Port,
  Ratio,
  Severity,
  IoErrOrParseErr,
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

// 6. Zero-copy Particle.SoA -> LIVE TypedArrays over WASM memory.buffer + ParticleSoAView round-trip!
{
  using batch = mod.makeParticles(); // default count = 4
  assert.equal(batch.length, 4);
  assert.equal(batch.x.buffer, mod.exports.memory.buffer, "ParticleSoA.x must alias WASM memory.buffer directly!");
  assert.equal(batch.y.buffer, mod.exports.memory.buffer);
  assert.equal(batch.mass.buffer, mod.exports.memory.buffer);
  assert.equal(batch.x[3], 7.0);
  assert.equal(batch.y[1], -2.5);
  assert.equal(batch.mass[2], 3.0);
  const wsum = mod.weightedXSum({ x: batch.x, y: batch.y, mass: batch.mass });
  assert.ok(Math.abs(wsum - 50.0) < 1e-9);
}

console.log("PASS: TypeScript WASM32 Issue #6 live test (0 imports, live memory.buffer OwnedSlice & std.SoA, all rich types, defaults, multi-fails, refinements)!");
