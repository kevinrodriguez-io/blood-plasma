#!/usr/bin/env python3
"""Aggregates Blood Plasma cross-language benchmark JSONL into results.json, RESULTS.md,
optional README.md benchmark table updates, strict regression checks, and CI invariant gates."""

from __future__ import annotations

import argparse
import json
import math
import platform
import re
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
    ("c11", "C11 (End-to-End)"),
    ("rust", "Rust"),
    ("swift6", "Swift 6"),
    ("kotlin_jni", "Kotlin/JNI"),
    ("java_raw_jni", "Java/Raw JNI"),
    ("csharp_dotnet", "C# (.NET)"),
    ("go_cgo", "Go (cgo)"),
    ("python3", "Python 3"),
    ("node_wasm32", "Node WASM32"),
]

REQUIRED_CI_LANGS = [
    "c11",
    "rust",
    "swift6",
    "kotlin_jni",
    "csharp_dotnet",
    "go_cgo",
    "python3",
    "node_wasm32",
]

REQUIRED_NATIVE_BENCH_CAPS: dict[str, float] = {
    "plasma_bench.bench_tier0_add_cents": 50.0,
    "plasma_bench.bench_tier1_aos_1k": 5_000.0,
    "plasma_bench.bench_tier1_aos_10k": 50_000.0,
    "plasma_bench.bench_tier1_soa_1k": 5_000.0,
    "plasma_bench.bench_tier1_soa_10k": 50_000.0,
    "plasma_bench.bench_tier2_pwf_small_str": 500.0,
    "plasma_bench.bench_tier2_pwf_snapshot": 5_000.0,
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
    lines.append(
        f"_Measured on `{data['cpu']}` ({data['os']} `{data['arch']}`) with `{data['blood_version']}` "
        f"(`--release` `-O3`), median of **21 timed rounds** (`p95` = 20th/21 sorted round, end-to-end encode + FFI + decode across all runners)._"
    )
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

    book_vals = [
        m["median_ns"]
        for m in results.get("tier1_soa_book_10k", {}).values()
        if isinstance(m.get("median_ns"), (int, float))
    ]
    if book_vals:
        lo_s = fmt_ns(min(book_vals)).replace("**", "")
        hi_s = fmt_ns(max(book_vals)).replace("**", "")
        book_note = f"{lo_s}" if lo_s == hi_s else f"{lo_s}–{hi_s}"
    else:
        book_note = "~5–11 µs"

    lines.append("")
    lines.append("### Methodology & 3-Tier Architecture Notes")
    lines.append("")
    lines.append("- **Tier 0 (`Direct`)**: register-passed scalars (`add_cents`) with zero buffer allocation or serialization.")
    lines.append(f"- **Tier 1 (`Blittable` / `std.SoA`)**: contiguous `@repr(C)` POD struct slices (`sum_candles`), contiguous `std.SoA` f64 column slices (`sum_soa_columns`), and stateful in-Blood `SoaCandleBook` handles (`sum_spread`, {book_note} for 10,000 rows even from Python and Node WASM32 because data stays in Blood memory).")
    lines.append("- **Tier 2 (`PWF v1` Wire)**: every runner performs full end-to-end wire encode, Blood FFI call, and output decode (including allocating & decoding all snapshot fields and 64 KiB `std.hot` spill drains).")
    lines.append("- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full report in `benches/RESULTS.md`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).")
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


def validate_metric(lang: str, bkey: str, m: dict[str, Any], errors: list[str]) -> None:
    for field in ("median_ns", "p95_ns", "ops_per_sec"):
        val = m.get(field)
        if not isinstance(val, (int, float)) or not math.isfinite(val) or val <= 0:
            errors.append(f"invalid {field}={val!r} for {lang}/{bkey}")


def check_wasm_size(data: dict[str, Any], base: dict[str, Any] | None, errors: list[str]) -> None:
    wasm = data.get("wasm", {})
    raw_b = wasm.get("raw_bytes", 0)
    gz_b = wasm.get("gzip_bytes", 0)
    if not isinstance(raw_b, int) or raw_b <= 0:
        errors.append(f"missing or non-positive wasm raw_bytes: {raw_b!r}")
    if not isinstance(gz_b, int) or gz_b <= 0:
        errors.append(f"missing or non-positive wasm gzip_bytes: {gz_b!r}")
    if base is not None:
        base_wasm = base.get("wasm", {})
        base_raw = base_wasm.get("raw_bytes", 0)
        base_gz = base_wasm.get("gzip_bytes", 0)
        if base_raw > 0 and raw_b > base_raw * 1.15:
            errors.append(f"wasm raw size regressed: {raw_b} B vs baseline {base_raw} B ({raw_b/base_raw:.2f}x > 1.15x)")
        if base_gz > 0 and gz_b > base_gz * 1.15:
            errors.append(f"wasm gzip size regressed: {gz_b} B vs baseline {base_gz} B ({gz_b/base_gz:.2f}x > 1.15x)")


def check_blood_bench_log(log_path: Path, errors: list[str]) -> None:
    if not log_path.exists():
        errors.append(f"blood bench log missing: {log_path}")
        return
    found: dict[str, float] = {}
    num_re = r"[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?"
    pat = re.compile(rf"^(plasma_bench\.\S+)\s+({num_re})\s+({num_re})")
    for line in log_path.read_text(encoding="utf-8").splitlines():
        m = pat.match(line.strip())
        if m:
            name, med_s, p95_s = m.group(1), m.group(2), m.group(3)
            med = float(med_s)
            p95 = float(p95_s)
            if not (math.isfinite(med) and med > 0 and math.isfinite(p95) and p95 > 0):
                errors.append(f"invalid blood bench numbers for {name}: med={med}, p95={p95}")
            else:
                found[name] = med
    for req, cap_ns in REQUIRED_NATIVE_BENCH_CAPS.items():
        if req not in found:
            errors.append(f"missing native blood bench result: {req}")
        elif found[req] > cap_ns:
            errors.append(f"native blood bench {req} too slow: {found[req]} ns > {cap_ns} ns")


def check_regression(
    data: dict[str, Any],
    baseline_path: Path,
    max_ratio: float,
    blood_bench_log: Path | None,
    cross_cpu_max_ratio: float | None = None,
    cross_cpu_spill_ratio: float | None = None,
) -> int:
    if not baseline_path.exists():
        print(f"FAIL: baseline file missing at {baseline_path}", file=sys.stderr)
        return 1
    base = json.loads(baseline_path.read_text(encoding="utf-8"))
    failures: list[str] = []

    check_wasm_size(data, base, failures)

    base_cpu = str(base.get("cpu", "")).strip()
    cur_cpu = str(data.get("cpu", "")).strip()
    cpu_mismatch = bool(base_cpu and cur_cpu and base_cpu != cur_cpu)
    if cpu_mismatch:
        print(f"NOTE: CPU SKU mismatch (current: `{cur_cpu}` vs baseline: `{base_cpu}`)")

    base_results = base.get("results", {})
    if not base_results:
        failures.append("baseline results.json contains no benchmark results")

    # Iterate baseline (NOT current data) so missing/renamed benchmarks or languages FAIL loudly
    for bkey, base_lang_map in base_results.items():
        cur_lang_map = data["results"].get(bkey)
        if not cur_lang_map:
            failures.append(f"missing benchmark '{bkey}' in current run")
            continue
        effective_ratio = max_ratio
        if cpu_mismatch:
            if bkey == "tier2_spill_64k" and cross_cpu_spill_ratio is not None:
                effective_ratio = max(max_ratio, cross_cpu_spill_ratio)
            elif cross_cpu_max_ratio is not None:
                effective_ratio = max(max_ratio, cross_cpu_max_ratio)
        for lang, base_metrics in base_lang_map.items():
            # Allow real kotlin_jni to supersede java_raw_jni baseline or vice versa only if explicitly mapped
            cur_metrics = cur_lang_map.get(lang)
            if cur_metrics is None:
                failures.append(f"missing {lang}/{bkey} in current run")
                continue
            validate_metric(lang, bkey, cur_metrics, failures)
            cur = cur_metrics["median_ns"]
            ref = base_metrics["median_ns"]
            if ref <= 0:
                failures.append(f"invalid baseline ref <= 0 for {lang}/{bkey}")
                continue
            # Tight 4 ns clock-jitter cushion for sub-10ns calls (no 25 ns loophole)
            if cur > max(ref * effective_ratio, ref + 4.0):
                failures.append(f"{lang}/{bkey}: {cur:.2f} ns vs baseline {ref:.2f} ns ({cur/ref:.2f}x > {effective_ratio}x)")

    if blood_bench_log is not None:
        check_blood_bench_log(blood_bench_log, failures)

    if failures:
        print("BENCHMARK REGRESSION GATE FAILED:", file=sys.stderr)
        for f in failures:
            print(f"  - {f}", file=sys.stderr)
        return 1
    mode = (
        f"same-CPU max_ratio={max_ratio}x"
        if not cpu_mismatch
        else f"cross-CPU max_ratio={cross_cpu_max_ratio or max_ratio}x, spill={cross_cpu_spill_ratio or max_ratio}x"
    )
    print(f"PASS: benchmark regression gate clean ({mode}, all baseline benchmarks verified)")
    return 0


def check_invariants(data: dict[str, Any], baseline_path: Path, strict_kotlin: bool, blood_bench_log: Path | None) -> int:
    """Hardware-independent CI gate enforced on BOTH macOS and Linux runners."""
    if not baseline_path.exists():
        print(f"FAIL: baseline file missing at {baseline_path}", file=sys.stderr)
        return 1
    failures: list[str] = []
    base = json.loads(baseline_path.read_text(encoding="utf-8"))
    check_wasm_size(data, base, failures)

    expected_langs = list(REQUIRED_CI_LANGS)
    if not strict_kotlin:
        # Allow local runs without kotlinc to report java_raw_jni instead of kotlin_jni
        if all("kotlin_jni" not in data["results"].get(b, {}) for b, _ in BENCH_ORDER):
            expected_langs = ["java_raw_jni" if x == "kotlin_jni" else x for x in expected_langs]

    for bkey, _ in BENCH_ORDER:
        row = data["results"].get(bkey)
        if not row:
            failures.append(f"missing benchmark row: {bkey}")
            continue
        for lang in expected_langs:
            m = row.get(lang)
            if m is None:
                failures.append(f"missing runner result: {lang}/{bkey}")
                continue
            validate_metric(lang, bkey, m, failures)

    # Architectural performance invariants (generous for virtualized CI VMs, tight enough to catch breakage)
    def get_ns(bkey: str, lang: str) -> float | None:
        return data["results"].get(bkey, {}).get(lang, {}).get("median_ns")

    for lang, cap in [("c11", 50.0), ("rust", 50.0), ("node_wasm32", 120.0)]:
        v = get_ns("tier0_add_cents", lang)
        if v is not None and v > cap:
            failures.append(f"Tier 0 invariant failed: {lang}/tier0_add_cents = {v:.2f} ns > {cap} ns")

    for lang in ("c11", "rust"):
        pod1k = get_ns("tier1_pod_1k", lang)
        soa1k = get_ns("tier1_soa_1k", lang)
        if pod1k is not None and pod1k > 5_000.0:
            failures.append(f"Tier 1 zero-copy invariant failed: {lang}/tier1_pod_1k = {pod1k:.1f} ns > 5000 ns")
        if pod1k is not None and soa1k is not None and soa1k > pod1k * 1.5:
            failures.append(f"Tier 1 SoA invariant failed: {lang}/tier1_soa_1k ({soa1k:.1f} ns) > 1.5x pod ({pod1k:.1f} ns)")

    for lang in expected_langs:
        book = get_ns("tier1_soa_book_10k", lang)
        if book is not None and book > 50_000.0:
            failures.append(f"Tier 1 in-Blood SoA invariant failed: {lang}/tier1_soa_book_10k = {book:.1f} ns > 50000 ns")
        small = get_ns("tier2_small_str", lang)
        spill = get_ns("tier2_spill_64k", lang)
        if small is not None and spill is not None and small >= spill:
            failures.append(f"Tier 2 inline-vs-spill invariant failed: {lang} small ({small:.1f} ns) >= spill ({spill:.1f} ns)")

    if blood_bench_log is not None:
        check_blood_bench_log(blood_bench_log, failures)

    if failures:
        print("BENCHMARK INVARIANT GATE FAILED:", file=sys.stderr)
        for f in failures:
            print(f"  - {f}", file=sys.stderr)
        return 1
    print(f"PASS: benchmark CI invariant gate clean ({len(expected_langs)} languages x {len(BENCH_ORDER)} benchmarks + WASM size + native blood bench)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--jsonl", required=True, type=Path)
    ap.add_argument("--json-out", required=True, type=Path)
    ap.add_argument("--md-out", required=True, type=Path)
    ap.add_argument("--blood-version", default="blood 0.0.26")
    ap.add_argument("--update-readme", type=Path, default=None)
    ap.add_argument("--check-regression", type=Path, default=None)
    ap.add_argument("--check-invariants", type=Path, default=None)
    ap.add_argument("--strict-kotlin", action="store_true")
    ap.add_argument("--blood-bench-log", type=Path, default=None)
    ap.add_argument("--max-ratio", type=float, default=2.5)
    ap.add_argument("--cross-cpu-max-ratio", type=float, default=None)
    ap.add_argument("--cross-cpu-spill-ratio", type=float, default=None)
    args = ap.parse_args()

    results: dict[str, dict[str, dict[str, float]]] = {}
    wasm_meta: dict[str, Any] = {}
    parse_errors: list[str] = []

    for lineno, raw_line in enumerate(args.jsonl.read_text(encoding="utf-8").splitlines(), start=1):
        line = raw_line.strip()
        if not line:
            continue
        try:
            rec = json.loads(line)
        except json.JSONDecodeError as exc:
            parse_errors.append(f"line {lineno}: malformed JSON ({exc}): {line[:120]}")
            continue
        if not isinstance(rec, dict):
            parse_errors.append(f"line {lineno}: expected JSON object")
            continue
        if rec.get("meta") == "wasm_size":
            wasm_meta = {
                "raw_bytes": rec.get("raw_bytes"),
                "gzip_bytes": rec.get("gzip_bytes"),
            }
            continue
        if "lang" in rec and "bench" in rec:
            lang = str(rec["lang"])
            bkey = str(rec["bench"])
            entry = {
                "median_ns": rec.get("median_ns"),
                "p95_ns": rec.get("p95_ns"),
                "ops_per_sec": rec.get("ops_per_sec"),
            }
            validate_metric(lang, bkey, entry, parse_errors)
            bucket = results.setdefault(bkey, {})
            if lang in bucket:
                parse_errors.append(f"line {lineno}: duplicate result row for {lang}/{bkey}")
            else:
                bucket[lang] = entry
        else:
            parse_errors.append(f"line {lineno}: unrecognized record keys {list(rec.keys())}")

    if parse_errors:
        print("BENCHMARK JSONL VALIDATION FAILED:", file=sys.stderr)
        for e in parse_errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    payload = {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "os": platform.system(),
        "arch": platform.machine(),
        "cpu": detect_cpu(),
        "blood_version": args.blood_version,
        "rounds": 21,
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
        rc = check_regression(
            payload,
            args.check_regression,
            args.max_ratio,
            args.blood_bench_log,
            args.cross_cpu_max_ratio,
            args.cross_cpu_spill_ratio,
        )
        if rc != 0:
            return rc

    if args.check_invariants is not None:
        rc = check_invariants(payload, args.check_invariants, args.strict_kotlin, args.blood_bench_log)
        if rc != 0:
            return rc

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
