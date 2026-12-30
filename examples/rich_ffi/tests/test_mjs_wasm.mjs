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
} from "../bindings/ts/rich.mjs";

const wasmPath = resolve(import.meta.dirname, "../../../target/rich_plasma.wasm");
const mod = await RichModule.load(readFileSync(wasmPath));

assert.throws(() => new Port(0), RangeError);
assert.throws(() => new Ratio(-0.1), RangeError);
assert.equal(mod.echoPort(new Port(443)), 443);

const ev = createEventRecord({
  id: "01020304-0506-0708-090a-0b0c0d0e0f10",
  endpoint: new URL("https://blood-lang.org/esm"),
  latency: 100,
  recordedAt: new Date("2026-05-01T00:00:00.000Z"),
  monotonic: 7n,
  coord: [42n, "esm"],
  nested: new Map([["x", [10n, null]]]),
});
assert.equal(ev.port.value, 8080);
assert.equal(ev.severity, Severity.Info);
const rt = mod.roundtripEvent(ev);
assert.equal(rt.latency, 150);
assert.equal(rt.monotonic, 8n);

assert.equal(mod.parseAndConnect("browser"), "connected:browser:443");
assert.throws(() => mod.parseAndConnect("bad_io"), IoErrOrParseErr);

const ramp = mod.makeF64Ramp(5);
const rv = ramp.view();
assert.equal(rv.buffer, mod.exports.memory.buffer);
assert.equal(rv[4], 6.0);
ramp.close();

const batch = mod.makeParticles(4);
assert.equal(batch.x.buffer, mod.exports.memory.buffer);
assert.ok(Math.abs(mod.weightedXSum({ x: batch.x, y: batch.y, mass: batch.mass }) - 50.0) < 1e-9);
batch.close();

console.log("PASS: Browser ESM (.mjs) WASM32 Issue #6 live test (zero-transpile JS, live memory.buffer OwnedSlice & std.SoA)!");
