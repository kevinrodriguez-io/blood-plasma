import assert from "node:assert/strict";
import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const root = resolve(__dirname, "..");
const webDir = resolve(process.argv[2] ?? "");
if (!process.argv[2]) {
  console.error("usage: node scripts/verify_pack_web_browser.mjs <packed-web-dir>");
  process.exit(2);
}

const mjs = readFileSync(resolve(webDir, "ledger.mjs"), "utf8");
const wasmBytes = readFileSync(resolve(webDir, "ledger_plasma.wasm"));

let chromium;
try {
  const pwUrl = pathToFileURL(
    resolve(root, "tests/conformance/runners/browser/node_modules/playwright/index.mjs"),
  ).href;
  ({ chromium } = await import(pwUrl));
} catch {
  console.error("Playwright is not installed under tests/conformance/runners/browser.");
  process.exit(2);
}

const html = `<!doctype html>
<html>
<head><meta charset="utf-8"><title>Blood Plasma Pack Web Browser Check</title></head>
<body>
<script type="module">
import { LedgerModule, PLASMA_ABI_HASH } from "/ledger.mjs";
async function run() {
  const modDefault = await LedgerModule.loadDefault({
    auditSink: { feeOverride: (a) => a / 20n, onTx: (o, d) => "default:" + o + ":" + d },
  });
  if (modDefault.addCents(20n, 22n) !== 42n) throw new Error("loadDefault addCents");
  const mod = await LedgerModule.loadUrl("/ledger_plasma.wasm", {
    auditSink: { feeOverride: (a) => a / 20n, onTx: (o, d) => "browser:" + o + ":" + d },
  });
  if (BigInt.asUintN(64, mod.exports.ledger_abi_hash()) !== PLASMA_ABI_HASH) {
    throw new Error("ABI hash mismatch");
  }
  if (mod.addCents(150n, 275n) !== 425n) throw new Error("addCents");
  const sum = mod.sumCandles([
    { ts: 1n, open: 10, close: 12.5 },
    { ts: 2n, open: 12.5, close: 15 },
  ]);
  if (sum !== 5.0) throw new Error("sumCandles=" + sum);
  const tr = mod.auditedTransfer("WEB", 1000n);
  if (tr !== "browser:WEB:950|net=950|fee=50") throw new Error("auditedTransfer=" + tr);
  const q = await mod.fetchQuoteAsync("BTC", 0n);
  if (q !== "QUOTE:BTC@0ms") throw new Error("fetchQuoteAsync=" + q);
  const acct = mod.createLedger("Browser", 1000n);
  try {
    if (acct.deposit(250n, "pack-web") !== 1250n) throw new Error("deposit");
  } finally {
    acct.close();
  }
  return "ok";
}
run()
  .then((v) => { window.__plasmaPackWebResult = { ok: true, value: v }; })
  .catch((e) => { window.__plasmaPackWebResult = { ok: false, error: String(e?.stack ?? e) }; });
</script>
</body>
</html>`;

const server = createServer((req, res) => {
  if (req.url === "/") {
    res.writeHead(200, { "content-type": "text/html; charset=utf-8" });
    res.end(html);
  } else if (req.url === "/ledger.mjs") {
    res.writeHead(200, { "content-type": "text/javascript; charset=utf-8" });
    res.end(mjs);
  } else if (req.url === "/ledger_plasma.wasm") {
    res.writeHead(200, { "content-type": "application/wasm" });
    res.end(wasmBytes);
  } else {
    res.writeHead(404);
    res.end("not found");
  }
});

await new Promise((res) => server.listen(0, "127.0.0.1", res));
const { port } = server.address();
let browser;
try {
  browser = await chromium.launch();
  const page = await browser.newPage();
  const pageErrors = [];
  page.on("pageerror", (e) => pageErrors.push(String(e)));
  await page.goto(`http://127.0.0.1:${port}/`, { waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => Boolean(window.__plasmaPackWebResult), { timeout: 10000 });
  const result = await page.evaluate(() => window.__plasmaPackWebResult);
  assert.deepEqual(pageErrors, [], `unexpected page errors: ${pageErrors.join("; ")}`);
  assert.equal(result.ok, true, result.error ?? "unknown browser error");
  console.log("PASS: plasma pack web verified in headless Chromium (Playwright)");
} finally {
  await browser?.close();
  server.close();
}
