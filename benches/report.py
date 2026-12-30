#!/usr/bin/env python3
"""Aggregates Blood Plasma cross-language benchmark JSONL into results.json, RESULTS.md,
optional README.md benchmark table updates, and CI regression checks."""

from __future__ import annotations

import argparse
import json
import platform
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

BENCH_ORDER = [
    ("tier0_add_cents", "Tier 0: `add_cents(a, b)` (register i64)"),
    ("tier1_pod_1k", "Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs)"),
    ("tier1_pod_10k", "Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs)"),
    ("tier1_soa_1k", "Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns)"),
    ("tier1_soa_10k", "Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns)"),
    ("tier1_soa_book_10k", "Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`)"),
    ("tier2_small_str", "Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch)"),
    ("tier2_snapshot", "Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`)"),
    ("tier2_spill_64k", "Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain)"),
]

LANG_ORDER = [
    ("c11", "C11"),
    ("rust", "Rust"),
    ("swift6", "Swift 6"),
    ("kotlin_jni", "Kotlin/JNI"),
    ("csharp_dotnet", "C# (.NET)"),
    ("go_cgo", "Go (cgo)"),
    ("python3", "Python 3"),
    ("node_wasm32", "Node WASM32"),
]

# Published reference baselines from UniFFI (RustBuffer + global handle map) and
# BoltFFI (3-tier direct/blittable/wire) benchmarks on Apple Silicon / Swift & Kotlin
# for transparent architectural comparison (clearly marked as published references).
PUBLISHED_REFS = {
    "tier0_add_cents": ("~15–40 ns (C ABI / JNA)", "~1.5–2.5 ns (Direct C)"),
    "tier1_pod_1k": ("~25–80 µs (RustBuffer copy/ser)", "~1–4 µs (Zero-copy slice)"),
    "tier1_pod_10k": ("~250–800 µs (RustBuffer copy/ser)", "~10–35 µs (Zero-copy slice)"),
    "tier2_small_str": ("~120–350 ns (RustBuffer alloc)", "~40–85 ns (Wire)"),
    "tier2_spill_64k": ("~18–45 µs (RustBuffer alloc+copy)", "~8–25 µs (Wire alloc+copy)"),
}


def fmt_ns(ns: float | None) -> str:
    if ns is None:
        return "—"
    if ns < 10.0:
        return f"**{ns:.2f} ns**"
    if ns < 1_000.0:
        return f"{ns:.1f} ns"
    if ns < 1_000_000.0:
        return f"{ns / 1_000.0:.2f} µs"
    return f"{ns / 1_000_000.0:.2f} ms"


def detect_cpu() -> str:
    try:
        if platform.system() == "Darwin":
            out = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
            if out:
                return out
        elif Path("/proc/cpuinfo").exists():
            for line in Path("/proc/cpuinfo").read_text().splitlines():
                if line.lower().startswith("model name"):
                    return line.split(":", 1)[1].strip()
    except Exception:
        pass
    return f"{platform.system()} {platform.machine()}"


def build_markdown(data: dict[str, Any]) -> str:
    results: dict[str, dict[str, dict[str, float]]] = data["results"]
    wasm = data.get("wasm", {})
    present_langs = [(k, lbl) for k, lbl in LANG_ORDER if any(k in results.get(b, {}) for b, _ in BENCH_ORDER)]

    lines: list[str] = []
    lines.append(f"_Measured on `{data['cpu']}` ({data['os']} `{data['arch']}`) with `{data['blood_version']}` (`--release` `-O3`), median of 9 timed rounds._")
    lines.append("")
    if wasm:
        raw_kb = wasm.get("raw_bytes", 0) / 1024.0
        gz_kb = wasm.get("gzip_bytes", 0) / 1024.0
        lines.append(
            f"**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** "
            f"`{raw_kb:.1f} KiB` raw / **`{gz_kb:.1f} KiB` gzip-9** (`{wasm.get('gzip_bytes', 0):,}` bytes)"
        )
        lines.append("")

    header = "| Benchmark | " + " | ".join(lbl for _, lbl in present_langs) + " |"
    sep = "|---|" + "|".join("---:" for _ in present_langs) + "|"
    lines.append(header)
    lines.append(sep)
    for bkey, blabel in BENCH_ORDER:
        row_map = results.get(bkey, {})
        cells = [fmt_ns(row_map.get(lk, {}).get("median_ns")) for lk, _ in present_langs]
        lines.append(f"| {blabel} | " + " | ".join(cells) + " |")

    lines.append("")
    lines.append("### Architectural Context vs. Published UniFFI & BoltFFI Reference Ranges")
    lines.append("")
    lines.append("| Workload | Blood Plasma (Measured Native Rust / C11) | BoltFFI (Published Ref.) | UniFFI (Published Ref.) |")
    lines.append("|---|---:|---:|---:|")
    for bkey, blabel in BENCH_ORDER:
        if bkey not in PUBLISHED_REFS:
            continue
        uniffi_ref, bolt_ref = PUBLISHED_REFS[bkey]
        row_map = results.get(bkey, {})
        c_ns = row_map.get("c11", {}).get("median_ns")
        rs_ns = row_map.get("rust", {}).get("median_ns")
        bp_cell = f"{fmt_ns(rs_ns)} / {fmt_ns(c_ns)}"
        lines.append(f"| {blabel} | {bp_cell} | {bolt_ref} | {uniffi_ref} |")

    lines.append("")
    lines.append("> Reproduce locally: `sh benches/run_benchmarks.sh` (JSON in `benches/results.json`, full report in `benches/RESULTS.md`).")
    return "\n".join(lines) + "\n"


def update_readme(readme_path: Path, md_block: str) -> None:
    start_marker = "<!-- PLASMA_BENCHMARKS_START -->"
    end_marker = "<!-- PLASMA_BENCHMARKS_END -->"
    text = readme_path.read_text(encoding="utf-8")
    replacement = f"{start_marker}\n{md_block}{end_marker}"
    if start_marker in text and end_marker in text:
        before = text.split(start_marker, 1)[0]
        after = text.split(end_marker, 1)[1]
        new_text = before + replacement + after
    else:
        new_text = text.rstrip() + "\n\n## Benchmarks\n\n" + replacement + "\n"
    readme_path.write_text(new_text, encoding="utf-8")


def check_regression(data: dict[str, Any], baseline_path: Path, max_ratio: float) -> int:
    if not baseline_path.exists():
        print(f"No baseline file at {baseline_path}; skipping regression comparison.")
        return 0
    base = json.loads(baseline_path.read_text(encoding="utf-8"))
    failures: list[str] = []
    # Check hard sanity caps + ratio against baseline (generous for shared CI runners)
    for bkey, lang_map in data["results"].items():
        base_lang_map = base.get("results", {}).get(bkey, {})
        for lang, metrics in lang_map.items():
            if lang not in base_lang_map:
                continue
            cur = metrics["median_ns"]
            ref = base_lang_map[lang]["median_ns"]
            if ref <= 0:
                continue
            # Ignore tiny sub-20ns noise floor differences
            if cur > max(ref * max_ratio, ref + 25.0):
                failures.append(f"{lang}/{bkey}: {cur:.2f} ns vs baseline {ref:.2f} ns ({cur/ref:.2f}x > {max_ratio}x)")
    wasm_gz = data.get("wasm", {}).get("gzip_bytes", 0)
    base_gz = base.get("wasm", {}).get("gzip_bytes", 0)
    if base_gz > 0 and wasm_gz > base_gz * 1.25:
        failures.append(f"wasm gzip size regressed: {wasm_gz} B vs baseline {base_gz} B")

    if failures:
        print("BENCHMARK REGRESSION DETECTED:", file=sys.stderr)
        for f in failures:
            print(f"  - {f}", file=sys.stderr)
        return 1
    print(f"PASS: benchmark regression gate clean (max_ratio={max_ratio}x)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--jsonl", required=True, type=Path)
    ap.add_argument("--json-out", required=True, type=Path)
    ap.add_argument("--md-out", required=True, type=Path)
    ap.add_argument("--blood-version", default="blood 0.0.26")
    ap.add_argument("--update-readme", type=Path, default=None)
    ap.add_argument("--check-regression", type=Path, default=None)
    ap.add_argument("--max-ratio", type=float, default=3.0)
    args = ap.parse_args()

    results: dict[str, dict[str, dict[str, float]]] = {}
    wasm_meta: dict[str, Any] = {}

    for raw_line in args.jsonl.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line.startswith("{"):
            continue
        try:
            rec = json.loads(line)
        except json.JSONDecodeError:
            continue
        if rec.get("meta") == "wasm_size":
            wasm_meta = {
                "raw_bytes": rec["raw_bytes"],
                "gzip_bytes": rec["gzip_bytes"],
            }
            continue
        if "lang" in rec and "bench" in rec:
            results.setdefault(rec["bench"], {})[rec["lang"]] = {
                "median_ns": rec["median_ns"],
                "p95_ns": rec["p95_ns"],
                "ops_per_sec": rec["ops_per_sec"],
            }

    payload = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "os": platform.system(),
        "arch": platform.machine(),
        "cpu": detect_cpu(),
        "blood_version": args.blood_version,
        "wasm": wasm_meta,
        "results": results,
    }
    args.json_out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")

    md = build_markdown(payload)
    args.md_out.write_text("# Blood Plasma Cross-Language Benchmark Results\n\n" + md, encoding="utf-8")
    print(md)

    if args.update_readme is not None:
        update_readme(args.update_readme, md)
        print(f"Updated benchmark table in {args.update_readme}")

    if args.check_regression is not None:
        return check_regression(payload, args.check_regression, args.max_ratio)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
