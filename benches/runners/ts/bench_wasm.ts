import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";
import { PlasmaBenchModule, type BenchCandle } from "../../bindings/ts/plasma_bench.ts";

const __dirname = dirname(fileURLToPath(import.meta.url));
const wasmPath = resolve(__dirname, "../../../target/plasma_bench_plasma.wasm");
const wasmBytes = readFileSync(wasmPath);
const wasmGzipBytes = gzipSync(wasmBytes, { level: 9 }).length;

const mod = await PlasmaBenchModule.load(wasmBytes);

let sink: unknown = 0;

function runBench(name: string, iters: number, fn: () => unknown): void {
  const warm = Math.max(Math.floor(iters / 4), 1);
  for (let i = 0; i < warm; i++) sink = fn();
  const samples: number[] = [];
  for (let s = 0; s < 9; s++) {
    const t0 = process.hrtime.bigint();
    for (let i = 0; i < iters; i++) sink = fn();
    const dt = Number(process.hrtime.bigint() - t0);
    samples.push(dt / iters);
  }
  samples.sort((a, b) => a - b);
  const med = samples[Math.floor(samples.length / 2)];
  const p95 = samples[Math.floor((samples.length * 95) / 100)];
  const ops = med > 0 ? 1e9 / med : 0;
  console.log(
    JSON.stringify({
      lang: "node_wasm32",
      bench: name,
      median_ns: Number(med.toFixed(3)),
      p95_ns: Number(p95.toFixed(3)),
      ops_per_sec: Number(ops.toFixed(1)),
    }),
  );
}

const c10k: BenchCandle[] = [];
const open10k: number[] = [];
const close10k: number[] = [];
for (let i = 0; i < 10_000; i++) {
  const o = 100.0 + i * 0.25;
  const cl = o + 0.5;
  c10k.push({ ts: BigInt(i), open: o, close: cl });
  open10k.push(o);
  close10k.push(cl);
}
const c1k = c10k.slice(0, 1_000);
const open1k = open10k.slice(0, 1_000);
const close1k = close10k.slice(0, 1_000);
const book10k = mod.createSoaCandleBook(10_000);

let acc = 0n;
runBench("tier0_add_cents", 200_000, () => {
  acc = mod.addCents(acc, 7n);
  return acc;
});
runBench("tier1_pod_1k", 1_000, () => mod.sumCandles(c1k));
runBench("tier1_pod_10k", 150, () => mod.sumCandles(c10k));
runBench("tier1_soa_1k", 2_000, () => mod.sumSoaColumns(open1k, close1k));
runBench("tier1_soa_10k", 300, () => mod.sumSoaColumns(open10k, close10k));
runBench("tier1_soa_book_10k", 2_000, () => book10k.sumSpread());
runBench("tier2_small_str", 20_000, () => mod.echoSmallStr("blood-plasma-ffi"));
runBench("tier2_snapshot", 10_000, () => mod.buildSnapshot(42n));
runBench("tier2_spill_64k", 1_000, () => mod.buildSpillPayload(65_536));

book10k.close();

// Emit WASM binary size metadata record for report.py
console.log(
  JSON.stringify({
    meta: "wasm_size",
    raw_bytes: wasmBytes.length,
    gzip_bytes: wasmGzipBytes,
    sink_keep: Boolean(sink),
  }),
);
