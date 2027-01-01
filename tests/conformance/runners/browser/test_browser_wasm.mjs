import assert from "node:assert/strict";
import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const root = resolve(__dirname, "../../../..");
const wasmBytes = readFileSync(resolve(root, "target/conformance_plasma.wasm"));
const esmJs = readFileSync(resolve(root, "tests/conformance/bindings/ts/conformance.mjs"), "utf8");

let chromium;
try {
  ({ chromium } = await import("playwright"));
} catch {
  console.error("Playwright is not installed (`npm install playwright && npx playwright install chromium`).");
  process.exit(2);
}

const html = `<!doctype html>
<html>
<head><meta charset="utf-8"><title>Blood Plasma Browser WASM Conformance</title></head>
<body>
<script type="module">
import { ConformanceModule, ConformanceError, PLASMA_ABI_HASH, Priority } from "/conformance.mjs";

function f32FromBits(u) {
  const dv = new DataView(new ArrayBuffer(4));
  dv.setUint32(0, u >>> 0, true);
  return dv.getFloat32(0, true);
}
function f64FromBits(u) {
  const dv = new DataView(new ArrayBuffer(8));
  dv.setBigUint64(0, u, true);
  return dv.getFloat64(0, true);
}
function f64ToBits(d) {
  const dv = new DataView(new ArrayBuffer(8));
  dv.setFloat64(0, d, true);
  return dv.getBigUint64(0, true);
}

async function run() {
  const mod = await ConformanceModule.loadUrl("/conformance_plasma.wasm");
  if (BigInt.asUintN(64, mod.exports.conformance_abi_hash()) !== PLASMA_ABI_HASH) {
    throw new Error("ABI hash mismatch");
  }
  const I64_MIN = -(1n << 63n);
  const U64_MAX = (1n << 64n) - 1n;
  const neg0F32 = f32FromBits(0x80000000);
  const neg0F64 = f64FromBits(0x8000000000000000n);
  const subF64 = f64FromBits(1n);

  if (mod.echoBool(true) !== true || mod.echoBool(false) !== false) throw new Error("bool");
  if (mod.echoI8(-128) !== -128 || mod.echoU8(255) !== 255) throw new Error("i8/u8");
  if (mod.echoI16(-32768) !== -32768 || mod.echoU16(65535) !== 65535) throw new Error("i16/u16");
  if (mod.echoI32(-2147483648) !== -2147483648 || mod.echoU32(4294967295) !== 4294967295) throw new Error("i32/u32");
  if (mod.echoI64(I64_MIN) !== I64_MIN || mod.echoU64(U64_MAX) !== U64_MAX) throw new Error("i64/u64");
  if (mod.echoPriority(Priority.Critical) !== Priority.Critical) throw new Error("priority");
  if (!Number.isNaN(mod.echoF32(Number.NaN)) || mod.echoF32(Number.POSITIVE_INFINITY) !== Number.POSITIVE_INFINITY || mod.echoF32(Number.NEGATIVE_INFINITY) !== Number.NEGATIVE_INFINITY) {
    throw new Error("f32 specials");
  }
  if (!Number.isNaN(mod.echoF64(Number.NaN))) throw new Error("f64 NaN");
  if (mod.f32Bits(neg0F32) !== 0x80000000) throw new Error("f32 -0.0");
  if (mod.f64Bits(neg0F64) !== 0x8000000000000000n) throw new Error("f64 -0.0");
  if (mod.f64Bits(subF64) !== 1n) throw new Error("f64 subnormal");

  const ex2 = mod.echoExtremes({
    vI8: -128, vU8: 255, vI16: -32768, vU16: 65535,
    vI32: -2147483648, vU32: 4294967295, vI64: I64_MIN, vU64: U64_MAX,
    vF32: neg0F32, vF64: subF64, priority: Priority.High,
  });
  if (ex2.vI64 !== I64_MIN || ex2.vU64 !== U64_MAX || f64ToBits(ex2.vF64) !== 1n) {
    throw new Error("echoExtremes mismatch");
  }
  const paddedSum = mod.sumOuterPadded([
    { tag: 3, inner: { id: 1n, weight: 10.5 } },
    { tag: 7, inner: { id: 2n, weight: 20.25 } },
  ]);
  if (Math.abs(paddedSum - 40.75) > 1e-12) throw new Error("sumOuterPadded mismatch");
  if (Math.abs(mod.dotF64Slices([1, 2, 3], [4, 5, 6]) - 32.0) > 1e-12) {
    throw new Error("dotF64Slices mismatch");
  }

  const uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\\u0301 血液プラズマ";
  if (mod.echoStr(uni) !== uni) throw new Error("unicode mismatch");
  if (mod.strByteLen(uni) !== BigInt(new TextEncoder().encode(uni).length)) throw new Error("strByteLen mismatch");
  const nul = new Uint8Array([0, 65, 0, 255, 0]);
  const echoed = mod.echoBytes(nul);
  if (echoed.length !== 5 || echoed[0] !== 0 || echoed[3] !== 255) throw new Error("bytes mismatch");
  const spill = mod.makeSpillStr(70000, 66);
  if (spill.length !== 70000 || spill[0] !== "B" || spill[69999] !== "B") throw new Error("spill mismatch");

  const m = new Map([
    ["empty", { tag: "Empty" }],
    ["pair", { tag: "IntPair", lo: I64_MIN, hi: U64_MAX }],
    ["blob", { tag: "TextBlob", text: uni, bytes: nul }],
    ["nested", { tag: "Nested", leaf: { label: "browser:" + uni, weight: -3.5, raw: nul }, priority: Priority.Critical }],
  ]);
  const envOut = mod.echoEnvelope({ data: [m], memo: uni, flag: true });
  const nested = envOut.data[0].get("nested");
  if (!envOut.flag || envOut.memo !== uni || envOut.data[0].get("pair").hi !== U64_MAX || nested.priority !== Priority.Critical || nested.leaf.label !== "browser:" + uni) {
    throw new Error("nested envelope mismatch");
  }

  let sawTypedErr = false;
  try { mod.validateKey("k", -9n); } catch (e) {
    sawTypedErr = e instanceof ConformanceError && e.detail.kind === "NegativeInput" && e.detail.value === -9n;
  }
  if (!sawTypedErr) throw new Error("typed error mismatch");

  const ctr = mod.createStressCounter("browser", 10n);
  if (ctr.add(5n) !== 15n || ctr.label() !== "browser:15") throw new Error("counter mismatch");
  if (ctr.appendNote(uni) !== 1n) throw new Error("appendNote mismatch");
  const notes = ctr.notes();
  if (notes.length !== 1 || notes[0] !== uni) throw new Error("notes mismatch");
  ctr.close();
  ctr.close();
  let sawUac = false;
  try { ctr.label(); } catch { sawUac = true; }
  if (!sawUac) throw new Error("use-after-close mismatch");

  if (mod.triggerTrapWire(0, "ok") !== "ok:ok") throw new Error("triggerTrapWire ok mismatch");
  let sawWasmTrap = false;
  try { mod.triggerTrapWire(1, "boom"); } catch (e) {
    sawWasmTrap = Boolean(e && e.name === "PlasmaTrapError" && e.code !== 0);
  }
  if (!sawWasmTrap) throw new Error("expected PlasmaTrapError on Blood trap");
  let sawRetired = false;
  try { mod.triggerTrapWire(0, "retired"); } catch (e) {
    sawRetired = Boolean(e && /retired after trap/.test(String(e.message || e)));
  }
  if (!sawRetired) throw new Error("expected retired WASM instance error after trap");
  const freshMod = await ConformanceModule.loadUrl("/conformance_plasma.wasm");
  if (freshMod.triggerTrapWire(0, "recovered") !== "ok:recovered") throw new Error("fresh-instance post-trap recovery mismatch");

  window.__PLASMA_RESULT = { ok: true, spillLen: spill.length };
}

run().catch((err) => {
  window.__PLASMA_RESULT = { ok: false, error: String(err && err.stack ? err.stack : err) };
});
</script>
</body>
</html>`;

const server = createServer((req, res) => {
  if (req.url === "/conformance_plasma.wasm") {
    res.writeHead(200, { "Content-Type": "application/wasm" });
    res.end(wasmBytes);
    return;
  }
  if (req.url === "/conformance.mjs") {
    res.writeHead(200, { "Content-Type": "text/javascript; charset=utf-8" });
    res.end(esmJs);
    return;
  }
  res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
  res.end(html);
});

await new Promise((resolveListen) => server.listen(0, "127.0.0.1", resolveListen));
const addr = server.address();
const port = typeof addr === "object" && addr ? addr.port : 0;

let browser;
try {
  browser = await chromium.launch({ headless: true });
  const page = await browser.newPage();
  const pageErrors = [];
  const consoleErrors = [];
  page.on("pageerror", (err) => pageErrors.push(String(err)));
  page.on("console", (msg) => {
    if (msg.type() === "error") consoleErrors.push(msg.text());
  });
  await page.goto(`http://127.0.0.1:${port}/`, { waitUntil: "load" });
  await page.waitForFunction(() => Boolean(window.__PLASMA_RESULT), { timeout: 15000 });
  const result = await page.evaluate(() => window.__PLASMA_RESULT);
  assert.deepEqual(pageErrors, [], `Browser page errors: ${pageErrors.join("; ")}`);
  assert.deepEqual(consoleErrors, [], `Browser console errors: ${consoleErrors.join("; ")}`);
  assert.equal(result.ok, true, `Browser WASM conformance failed: ${result.error}`);
  assert.equal(result.spillLen, 70000);
  console.log("PASS: Playwright Headless Chromium Browser WASM32 conformance suite!");
} finally {
  if (browser) await browser.close();
  server.close();
}
