#!/usr/bin/env python3
"""Zero-drift documentation checker for Blood Plasma.

Verifies that:
1. CLI flags handled in pkg/plasma/main.blood match usage_text() and docs/reference/cli.md.
2. Status/poll/flag/wire constants in pkg/plasma_rt/{lib,wire}.blood match docs.
3. TOML sections and keys in pkg/plasma/pack_config.blood appear in docs/reference/plasma-toml.md.
4. mkdocs.yml nav matches docs/**/*.md with no broken or orphaned pages.
5. Relative markdown links and #heading anchors resolve across all authored docs.
6. README.md preserves PLASMA_BENCHMARKS_START/END markers and benches/chart.svg is valid XML.
"""

from __future__ import annotations

import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def slugify_heading(text: str) -> str:
    # Strip inline markdown formatting (links, code ticks, emphasis)
    s = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    s = re.sub(r"<[^>]+>", "", s)
    s = s.replace("`", "").strip().lower()
    # GitHub-style anchor slug: remove punctuation except spaces/hyphens/underscores
    s = re.sub(r"[^\w\s-]", "", s)
    s = re.sub(r"\s+", "-", s).strip("-")
    return s


def extract_headings(md_path: Path) -> set[str]:
    anchors: set[str] = set()
    in_fence = False
    for line in md_path.read_text(encoding="utf-8").splitlines():
        if line.strip().startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        m = re.match(r"^#{1,6}\s+(.+?)\s*$", line)
        if m:
            anchors.add(slugify_heading(m.group(1)))
    return anchors


def check_cli_flags(errors: list[str]) -> None:
    main_blood = (ROOT / "pkg/plasma/main.blood").read_text(encoding="utf-8")
    m_usage = re.search(r'priv fn usage_text\(\) -> str \{\s*"""(.*?)"""', main_blood, re.S)
    if not m_usage:
        errors.append("could not locate usage_text() in pkg/plasma/main.blood")
        return
    usage = m_usage.group(1)
    cli_md = (ROOT / "docs/reference/cli.md").read_text(encoding="utf-8")

    # Extract flags handled in generate & pack CLI parsers (exclude help flags)
    flag_set: set[str] = set()
    for pat in (
        r'args\[i\]\s*==\s*"(--[a-z][a-z0-9-]*)"',
        r'flag\s*==\s*"(--[a-z][a-z0-9-]*)"',
    ):
        for flag in re.findall(pat, main_blood):
            if flag != "--help":
                flag_set.add(flag)

    if not flag_set:
        errors.append("extracted zero CLI flags from pkg/plasma/main.blood")
        return

    for flag in sorted(flag_set):
        if flag not in usage:
            errors.append(f"CLI flag {flag} missing from usage_text() in pkg/plasma/main.blood")
        if flag not in cli_md:
            errors.append(f"CLI flag {flag} missing from docs/reference/cli.md")


def check_constants(errors: list[str]) -> None:
    lib_blood = (ROOT / "pkg/plasma_rt/lib.blood").read_text(encoding="utf-8")
    wire_blood = (ROOT / "pkg/plasma_rt/wire.blood").read_text(encoding="utf-8")
    status_md = (ROOT / "docs/reference/status-codes.md").read_text(encoding="utf-8")
    pwf_md = (ROOT / "docs/internals/pwf-v1.md").read_text(encoding="utf-8")

    for name, val in re.findall(r"pub const ([A-Z0-9_]+):\s*[ui](?:8|16|32|64)\s*=\s*(\d+)", lib_blood):
        pat = rf"`{re.escape(name)}`\s*\|\s*`{re.escape(val)}`"
        if not re.search(pat, status_md):
            errors.append(f"constant {name} = {val} missing or mismatched in docs/reference/status-codes.md")

    for name, val in re.findall(r"pub const ([A-Z0-9_]+):\s*[ui](?:8|16|32|64)\s*=\s*(\d+)", wire_blood):
        if not re.search(rf"{re.escape(name)}\s*=\s*{re.escape(val)}", pwf_md):
            errors.append(f"constant {name} = {val} missing or mismatched in docs/internals/pwf-v1.md")


def check_plasma_toml(errors: list[str]) -> None:
    src = (ROOT / "pkg/plasma/pack_config.blood").read_text(encoding="utf-8")
    toml_md = (ROOT / "docs/reference/plasma-toml.md").read_text(encoding="utf-8")

    m_sec = re.search(r"priv fn is_known_toml_section\(.*?\n\}", src, re.S)
    if not m_sec:
        errors.append("could not locate is_known_toml_section in pkg/plasma/pack_config.blood")
        return
    sections = set(re.findall(r'sec\s*==\s*"([a-z0-9_.]+)"', m_sec.group(0)))
    for sec in sorted(sections):
        if f"[{sec}]" not in toml_md:
            errors.append(f"TOML section [{sec}] missing from docs/reference/plasma-toml.md")

    m_kv = re.search(r"priv fn apply_toml_kv\(.*?\n\}\n", src, re.S)
    if not m_kv:
        errors.append("could not locate apply_toml_kv in pkg/plasma/pack_config.blood")
        return
    keys = set(re.findall(r'key\s*==\s*"([a-z0-9_]+)"', m_kv.group(0)))
    for key in sorted(keys):
        if not re.search(rf"\b{re.escape(key)}\b", toml_md):
            errors.append(f"TOML key '{key}' missing from docs/reference/plasma-toml.md")


def check_mkdocs_nav(errors: list[str]) -> None:
    mkdocs_txt = (ROOT / "mkdocs.yml").read_text(encoding="utf-8")
    nav_files = set(re.findall(r":\s+([A-Za-z0-9_./-]+\.md)\s*$", mkdocs_txt, re.M))
    docs_dir = ROOT / "docs"
    disk_files = {p.relative_to(docs_dir).as_posix() for p in docs_dir.rglob("*.md")}

    for rel in sorted(nav_files - disk_files):
        errors.append(f"mkdocs.yml references missing file: docs/{rel}")
    for rel in sorted(disk_files - nav_files):
        errors.append(f"orphan doc not listed in mkdocs.yml: docs/{rel}")


def check_markdown_links(errors: list[str]) -> None:
    authored: list[Path] = []
    for name in ("README.md", "AGENTS.md", "CONTRIBUTING.md", "CHANGELOG.md"):
        p = ROOT / name
        if p.exists():
            authored.append(p)
    authored.extend(sorted((ROOT / "docs").rglob("*.md")))
    for extra in (
        ROOT / "examples/ledger/README.md",
        ROOT / "examples/rich_ffi/README.md",
        ROOT / "apps/pulse/README.md",
        ROOT / "benches/RESULTS.md",
    ):
        if extra.exists():
            authored.append(extra)

    heading_cache: dict[Path, set[str]] = {}
    link_re = re.compile(r"!?\[[^\]]*\]\(([^)]+)\)")

    for md_path in authored:
        text = md_path.read_text(encoding="utf-8")
        in_fence = False
        for lineno, line in enumerate(text.splitlines(), start=1):
            if line.strip().startswith("```"):
                in_fence = not in_fence
                continue
            if in_fence:
                continue
            for m in link_re.finditer(line):
                target = m.group(1).strip().split()[0]
                if not target or target.startswith(("http://", "https://", "mailto:")):
                    continue
                if target.startswith("#"):
                    file_part = ""
                    anchor = target[1:]
                elif "#" in target:
                    file_part, anchor = target.split("#", 1)
                else:
                    file_part, anchor = target, ""

                dest = (md_path.parent / file_part).resolve() if file_part else md_path.resolve()
                if not dest.exists():
                    rel_src = md_path.relative_to(ROOT).as_posix()
                    errors.append(f"{rel_src}:{lineno}: broken relative link '{target}'")
                    continue
                if anchor and dest.is_file() and dest.suffix == ".md":
                    headings = heading_cache.setdefault(dest, extract_headings(dest))
                    if anchor.lower() not in headings:
                        rel_src = md_path.relative_to(ROOT).as_posix()
                        errors.append(f"{rel_src}:{lineno}: missing anchor '#{anchor}' in {dest.relative_to(ROOT).as_posix()}")


def check_readme_markers_and_chart(errors: list[str]) -> None:
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    for marker in ("<!-- PLASMA_BENCHMARKS_START -->", "<!-- PLASMA_BENCHMARKS_END -->"):
        if marker not in readme:
            errors.append(f"README.md missing benchmark marker: {marker}")
    svg_files = [ROOT / "benches/chart.svg", *sorted((ROOT / "docs/assets").glob("*.svg"))]
    for svg in svg_files:
        if not svg.exists():
            errors.append(f"SVG asset missing: {svg.relative_to(ROOT).as_posix()}")
        else:
            try:
                ET.parse(svg)
            except ET.ParseError as exc:
                errors.append(f"{svg.relative_to(ROOT).as_posix()} invalid XML: {exc}")

    license_path = ROOT / "LICENSE"
    if not license_path.exists():
        errors.append("LICENSE missing")
    else:
        lic_txt = license_path.read_text(encoding="utf-8")
        for needle in ("Apache License", "Version 2.0, January 2004", "END OF TERMS AND CONDITIONS", "APPENDIX:"):
            if needle not in lic_txt:
                errors.append(f"LICENSE missing expected Apache 2.0 marker: {needle!r}")


def main() -> int:
    errors: list[str] = []
    check_cli_flags(errors)
    check_constants(errors)
    check_plasma_toml(errors)
    check_mkdocs_nav(errors)
    check_markdown_links(errors)
    check_readme_markers_and_chart(errors)

    if errors:
        print("DOCS DRIFT CHECK FAILED:", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1
    print("PASS: docs, CLI usage, plasma.toml schema, constants, mkdocs nav, links, and benchmark chart are in sync")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
