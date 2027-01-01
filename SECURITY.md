# Security Policy

## Supported Versions

Blood Plasma is pre-1.0 software targeting Blood `0.0.28`.

| Version / Branch | Supported |
|---|---|
| `main` | Yes |
| `0.1.x` | Yes |
| Older commits | No |

## Scope

Security reports are especially welcome for:

- **Wire format parsing (`PWF v1`)** in `pkg/plasma_rt/{wire,codec,buf}.blood` and generated foreign decoders (out-of-bounds reads, integer/allocation overflows, recursion-depth bypasses past `MAX_WIRE_DEPTH = 64`).
- **Handle, thread, trap-firewall, async, and stream lifetimes** in `pkg/plasma_rt/{handles,async_rt,stream}.blood` and generated target wrappers (use-after-free, double-free, data races, trap leakage, poison bypass).
- **`std.Unsafe` boundary leaks** in `pkg/plasma_rt/` or generated code outside `layer S.Foreign`.
- **Packaging and supply chain** in `pkg/plasma/pack.blood`, `scripts/`, and `.github/workflows/ci.yml` (command injection, path traversal, archive/checksum verification issues).

Note: Upstream Blood compiler/runtime issues should also be reported to [anomalyco/blood](https://github.com/anomalyco/blood).

## Reporting a Vulnerability

**Do not open a public GitHub issue for security vulnerabilities.**

Instead, please report privately via **GitHub Private Vulnerability Reporting** (`Security` tab → `Report a vulnerability` on this repository).

Include:

- A concise description of the issue and its potential impact.
- Affected target language(s), commit SHA, Blood version, and OS/architecture.
- A minimal contract snippet, malformed wire input, or reproduction steps.

## Response & Disclosure

- We aim to acknowledge reports within **5 business days** and follow up with an initial triage assessment once reproduced.
- Fixes are developed privately, validated with regression tests and the fuzzing suites (`fuzz_tests.blood`, `conformance_tests.blood`, and `conformance.fuzz10m.main`), and published with a summary in [CHANGELOG.md](CHANGELOG.md).
- Please allow reasonable time for a fix before public disclosure.
