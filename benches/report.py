#!/usr/bin/env python3
"""Aggregates Blood Plasma cross-language benchmark JSONL into results.json, RESULTS.md,
optional README.md benchmark table updates, strict regression checks, and CI invariant gates."""

from __future__ import annotations

import argparse
import html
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
    lines.append("- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full dual-OS + `p95` report in `benches/RESULTS.md`, chart in `benches/chart.svg`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).")
    return "\n".join(lines) + "\n"


def build_p95_table(data: dict[str, Any]) -> str:
    results: dict[str, dict[str, dict[str, float]]] = data["results"]
    present_langs = [(k, lbl) for k, lbl in LANG_ORDER if any(k in results.get(b, {}) for b, _ in BENCH_ORDER)]
    lines = [
        "| Benchmark | " + " | ".join(lbl for _, lbl in present_langs) + " |",
        "|---|" + "|".join("---:" for _ in present_langs) + "|",
    ]
    for bkey, blabel in BENCH_ORDER:
        row_map = results.get(bkey, {})
        cells = [fmt_ns(row_map.get(lk, {}).get("p95_ns")) for lk, _ in present_langs]
        lines.append(f"| {blabel} | " + " | ".join(cells) + " |")
    return "\n".join(lines) + "\n"


def build_full_results_md(
    primary: dict[str, Any],
    extras: list[tuple[str, dict[str, Any]]],
    has_chart: bool,
) -> str:
    parts = ["# Blood Plasma Cross-Language Benchmark Results", ""]
    if has_chart:
        parts.extend(["![Blood Plasma cross-language latency chart](chart.svg)", ""])
    parts.append(f"## Primary Run — {primary.get('os', '')} `{primary.get('arch', '')}` (`{primary.get('cpu', '')}`)")
    parts.append("")
    parts.append(build_markdown(primary).rstrip())
    parts.append("")
    parts.append("### Primary `p95` Latency (20th of 21 Timed Rounds)")
    parts.append("")
    parts.append(build_p95_table(primary).rstrip())
    parts.append("")
    for label, edata in extras:
        parts.append(f"## {label} — {edata.get('os', '')} `{edata.get('arch', '')}` (`{edata.get('cpu', '')}`)")
        parts.append("")
        parts.append(build_markdown(edata).rstrip())
        parts.append("")
        parts.append(f"### {label} `p95` Latency (20th of 21 Timed Rounds)")
        parts.append("")
        parts.append(build_p95_table(edata).rstrip())
        parts.append("")
    parts.append("## Benchmark Gates Enforced in CI")
    parts.append("")
    parts.append("- **Tier 0 register ceiling**: C11 and Rust `<= 50 ns`, Node WASM32 `<= 120 ns` (`add_cents`).")
    parts.append("- **Tier 1 zero-copy ceiling**: C11 and Rust `sum_candles` (1k) `<= 5 µs`; `sum_soa_columns` (1k) `<= 1.5x` AoS.")
    parts.append("- **Tier 1 in-Blood `std.SoA`**: `SoaCandleBook.sum_spread` (10k rows) `<= 50 µs` across every language.")
    parts.append("- **Tier 2 inline vs. spill**: `echo_small_str` (4 KiB scratch) strictly faster than `build_spill_payload` (64 KiB `std.hot` spill).")
    parts.append("- **WASM32 binary size**: raw and gzip-9 bytes must stay within `1.15x` of the checked-in baseline.")
    parts.append("- **Regression cap**: same-CPU median `<= 2.5x` (with a 4 ns sub-10 ns jitter cushion).")
    parts.append("")
    return "\n".join(parts)


CHART_PANELS = [
    ("tier0_add_cents", "Tier 0 · add_cents(a, b) (register i64)"),
    ("tier1_pod_10k", "Tier 1 · sum_candles (10,000 @repr(C) structs)"),
    ("tier1_soa_book_10k", "Tier 1 · SoaCandleBook.sum_spread (10,000 in-Blood SoA)"),
    ("tier2_small_str", "Tier 2 · echo_small_str (16 B, 4 KiB inline scratch)"),
]

CHART_LANG_COLORS = {
    "c11": "#0ea5e9",
    "rust": "#f97316",
    "swift6": "#ef4444",
    "kotlin_jni": "#8b5cf6",
    "csharp_dotnet": "#6366f1",
    "go_cgo": "#14b8a6",
    "python3": "#eab308",
    "node_wasm32": "#22c55e",
}


def render_svg_chart(data: dict[str, Any]) -> str:
    """Renders a self-contained light/dark SVG bar chart on a log10 latency scale."""
    results = data.get("results", {})
    langs = [
        (k, lbl.replace(" (End-to-End)", ""))
        for k, lbl in LANG_ORDER
        if k in CHART_LANG_COLORS and any(k in results.get(bk, {}) for bk, _ in CHART_PANELS)
    ]
    width = 920
    pad_x = 24
    panel_gap = 28
    panel_w = (width - pad_x * 2 - panel_gap) // 2
    row_h = 20
    row_gap = 5
    panel_header_h = 26
    panel_h = panel_header_h + len(langs) * (row_h + row_gap) + 22
    top_y = 68
    height = top_y + panel_h * 2 + 34 + 34
    label_w = 104
    value_w = 64
    bar_x_off = label_w
    bar_max_w = panel_w - label_w - value_w - 8

    wasm = data.get("wasm", {})
    wasm_note = ""
    if wasm.get("gzip_bytes"):
        wasm_note = f"  ·  WASM32 {wasm['raw_bytes'] / 1024:.1f} KiB raw / {wasm['gzip_bytes'] / 1024:.1f} KiB gzip-9"
    subtitle = f"{data.get('cpu', '')} ({data.get('os', '')} {data.get('arch', '')}) · median of {data.get('rounds', 21)} rounds · lower is better (log scale){wasm_note}"

    svg: list[str] = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}" role="img" aria-labelledby="bp-chart-title bp-chart-desc">',
        "  <title id=\"bp-chart-title\">Blood Plasma Cross-Language FFI Latency</title>",
        f"  <desc id=\"bp-chart-desc\">{html.escape(subtitle)}</desc>",
        "  <style>",
        "    :root { --bg: #ffffff; --card: #f8fafc; --border: #e2e8f0; --fg: #0f172a; --muted: #64748b; --track: #e2e8f0; --grid: #cbd5e1; }",
        "    @media (prefers-color-scheme: dark) { :root { --bg: #0d1117; --card: #161b22; --border: #30363d; --fg: #e6edf3; --muted: #8b949e; --track: #21262d; --grid: #30363d; } }",
        "    text { font-family: ui-sans-serif, -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif; }",
        "    .mono { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }",
        "    .bg { fill: var(--bg); }",
        "    .panel { fill: var(--card); stroke: var(--border); stroke-width: 1; }",
        "    .track { fill: var(--track); }",
        "    .title { fill: var(--fg); font-size: 17px; font-weight: 700; }",
        "    .subtitle { fill: var(--muted); font-size: 11.5px; }",
        "    .ptitle { fill: var(--fg); font-size: 12px; font-weight: 600; }",
        "    .lbl { fill: var(--muted); font-size: 11px; }",
        "    .val { fill: var(--fg); font-size: 10.5px; font-weight: 600; }",
        "    .tick { fill: var(--muted); font-size: 9.5px; }",
        "    .grid { stroke: var(--grid); stroke-width: 0.75; stroke-dasharray: 2,3; }",
        "  </style>",
        f'  <rect class="bg" x="0" y="0" width="{width}" height="{height}" rx="12" />',
        f'  <text class="title" x="{pad_x}" y="30">Blood Plasma · End-to-End Cross-Language FFI Latency</text>',
        f'  <text class="subtitle" x="{pad_x}" y="49">{html.escape(subtitle)}</text>',
    ]

    for pidx, (bkey, ptitle) in enumerate(CHART_PANELS):
        col = pidx % 2
        row = pidx // 2
        px = pad_x + col * (panel_w + panel_gap)
        py = top_y + row * (panel_h + 24)
        svg.append(f'  <rect class="panel" x="{px}" y="{py}" width="{panel_w}" height="{panel_h}" rx="10" />')
        svg.append(f'  <text class="ptitle" x="{px + 12}" y="{py + 18}">{html.escape(ptitle)}</text>')

        row_map = results.get(bkey, {})
        vals = [row_map[k]["median_ns"] for k, _ in langs if k in row_map and row_map[k].get("median_ns", 0) > 0]
        if not vals:
            continue
        min_exp = math.floor(math.log10(max(min(vals), 1.0)))
        max_exp = math.ceil(math.log10(max(vals) * 1.15))
        if max_exp <= min_exp:
            max_exp = min_exp + 1

        def x_pos(ns: float) -> float:
            clamped = max(ns, 10 ** min_exp)
            frac = (math.log10(clamped) - min_exp) / (max_exp - min_exp)
            return px + bar_x_off + max(0.0, min(1.0, frac)) * bar_max_w

        bar_top = py + panel_header_h
        bar_bottom = bar_top + len(langs) * (row_h + row_gap) - row_gap
        for exp in range(min_exp, max_exp + 1):
            tx = px + bar_x_off + ((exp - min_exp) / (max_exp - min_exp)) * bar_max_w
            svg.append(f'  <line class="grid" x1="{tx:.1f}" y1="{bar_top}" x2="{tx:.1f}" y2="{bar_bottom}" />')
            t_ns = 10 ** exp
            t_lbl = f"{int(t_ns)}ns" if t_ns < 1000 else (f"{t_ns // 1000}µs" if t_ns < 1_000_000 else f"{t_ns // 1_000_000}ms")
            anchor = "start" if exp == min_exp else ("end" if exp == max_exp else "middle")
            svg.append(f'  <text class="tick mono" x="{tx:.1f}" y="{bar_bottom + 13}" text-anchor="{anchor}">{t_lbl}</text>')

        for lidx, (lk, llbl) in enumerate(langs):
            ly = bar_top + lidx * (row_h + row_gap)
            svg.append(f'  <text class="lbl" x="{px + label_w - 8}" y="{ly + 14}" text-anchor="end">{html.escape(llbl)}</text>')
            svg.append(f'  <rect class="track" x="{px + bar_x_off}" y="{ly + 3}" width="{bar_max_w}" height="{row_h - 6}" rx="4" />')
            metric = row_map.get(lk)
            if metric and metric.get("median_ns", 0) > 0:
                med = metric["median_ns"]
                bw = max(4.0, x_pos(med) - (px + bar_x_off))
                color = CHART_LANG_COLORS[lk]
                val_txt = fmt_ns(med).replace("**", "")
                svg.append(f'  <rect fill="{color}" x="{px + bar_x_off}" y="{ly + 3}" width="{bw:.1f}" height="{row_h - 6}" rx="4" />')
                svg.append(f'  <text class="val mono" x="{px + bar_x_off + bar_max_w + 6}" y="{ly + 14}">{html.escape(val_txt)}</text>')

    svg.append(f'  <text class="subtitle" x="{pad_x}" y="{height - 14}">Generated by benches/report.py from benches/results.json · Includes full wire encode + FFI call + decode on every runner</text>')
    svg.append("</svg>\n")
    return "\n".join(svg)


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
    ap.add_argument("--jsonl", type=Path, default=None)
    ap.add_argument("--from-json", type=Path, default=None)
    ap.add_argument("--json-out", type=Path, default=None)
    ap.add_argument("--md-out", required=True, type=Path)
    ap.add_argument("--chart-out", type=Path, default=None)
    ap.add_argument("--extra-baseline", action="append", default=[], help="LABEL=PATH to append in md-out")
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

    if args.from_json is None and args.jsonl is None:
        ap.error("one of --jsonl or --from-json is required")

    if args.from_json is not None:
        payload = json.loads(args.from_json.read_text(encoding="utf-8"))
        if args.json_out is not None and args.json_out.resolve() != args.from_json.resolve():
            args.json_out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    else:
        if args.json_out is None:
            ap.error("--json-out is required when using --jsonl")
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

    extras: list[tuple[str, dict[str, Any]]] = []
    for spec in args.extra_baseline:
        if "=" not in spec:
            ap.error(f"--extra-baseline expects LABEL=PATH, got {spec!r}")
        lbl, path_str = spec.split("=", 1)
        extras.append((lbl.strip(), json.loads(Path(path_str.strip()).read_text(encoding="utf-8"))))

    if args.chart_out is not None:
        args.chart_out.write_text(render_svg_chart(payload), encoding="utf-8")
        print(f"Wrote benchmark chart to {args.chart_out}")

    md = build_markdown(payload)
    full_md = build_full_results_md(payload, extras, has_chart=args.chart_out is not None)
    args.md_out.write_text(full_md, encoding="utf-8")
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
