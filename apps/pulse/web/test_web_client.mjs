import assert from "node:assert/strict";
import { PulseModule, PLASMA_ABI_HASH, PulseError } from "../bindings/ts/pulse.mjs";

const BASE = process.env.PULSE_URL ?? "http://127.0.0.1:8787";

// 1. Verify the server serves the Web UI HTML and browser ESM module
const htmlResp = await fetch(`${BASE}/`);
assert.equal(htmlResp.status, 200);
assert.ok((await htmlResp.text()).includes("Pulse · Blood Plasma Proof of Fire"));

const mjsResp = await fetch(`${BASE}/pulse.mjs`);
assert.equal(mjsResp.status, 200);
assert.ok((await mjsResp.text()).includes("PulseModule"));

// 2. Fetch `pulse_plasma.wasm` straight from the HTTP server just like a browser!
const pulse = await PulseModule.loadUrl(`${BASE}/pulse_plasma.wasm`);

const title = "Stream WebAssembly browser telemetry";
const urgency = 7;
const impact = 8;

const localScore = pulse.priorityScore(urgency, impact);
const localBadge = pulse.formatBadge(title, urgency, impact);
assert.equal(localScore, 74);
assert.equal(localBadge, "[P1:74] Stream WebAssembly browser telemetry");

// Verify typed PulseError in browser JS ESM
let caughtInvalid = false;
try {
  pulse.formatBadge("bad", 99, 5);
} catch (e) {
  if (e instanceof PulseError && e.detail.kind === "InvalidPriority") caughtInvalid = true;
}
assert.ok(caughtInvalid, "Expected PulseError.InvalidPriority");

// Tier 1 zero-copy POD slice in browser WASM
const avg = pulse.summarizeSamples([
  { tsMs: 1n, latencyUs: 92.0, load: 1.0 },
  { tsMs: 2n, latencyUs: 148.0, load: 3.0 },
]);
assert.equal(avg, 134.0);

// 3. Dispatch live to Node WASM server and verify parity
const postResp = await fetch(`${BASE}/api/tasks`, {
  method: "POST",
  headers: { "content-type": "application/json" },
  body: JSON.stringify({ title, urgency, impact }),
});
assert.equal(postResp.status, 201);
const body = await postResp.json();
assert.equal(body.priority, localScore);
assert.equal(body.badge, localBadge);

console.log(
  `[web-wasm-client] ABI 0x${PLASMA_ABI_HASH.toString(16)} | browser Blood WASM == Node WASM -> ${body.badge} (id=${body.id})`
);
