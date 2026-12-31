# Python 3.11+ Target

- **Generators:** [`pkg/plasma/gen_python.blood`](../../pkg/plasma/gen_python.blood), [`pkg/plasma/gen_python_abi3.blood`](../../pkg/plasma/gen_python_abi3.blood)
- **Output layout:** `<pfx>.py` (plus CPython `abi3` C-extension, `.pyi` stubs, and PEP 427 `.whl` when packed)

## Backends

| Backend | Flag | Highlights |
|---|---|---|
| **`abi3`** *(default in `plasma pack`)* | `--backend abi3` / `--abi3` | CPython Limited API C-extension; validates unaligned `memoryview` buffers; produces `manylinux_*` wheels verified by `auditwheel` in Linux CI |
| **`ctypes`** | `--backend ctypes` / `--ctypes` | Zero native build dependencies; pure Python `ctypes` wrapper |

## Key Features

- Frozen, slotted dataclasses (`@dataclass(frozen=True, slots=True)`).
- PEP 484 type annotations & `.pyi` stubs checked with `mypy` in CI.
- Context managers for both object handles (`with lib.create_ledger(...) as acct:`) and thread registration (`PlasmaThreadGuard`).
- Automatic docstring escaping (including trailing quotes) and `"""..."""` preservation from Blood source.
- Standard-library type mapping: `uuid.UUID`, `timedelta`, timezone-aware UTC `datetime`, `dict`, `set`, `tuple`, `int | None`.

## Idiomatic Usage

```python
with lib.create_ledger("Dave", 1000) as acct:
    total = lib.sum_candles([Candle(ts=1, open=10.0, close=12.5)])
    balance = acct.deposit(500, "payroll")
```

See [`examples/ledger/tests/test_python.py`](../../examples/ledger/tests/test_python.py).

## Packaging

```sh
plasma pack python examples/ledger --out dist/python
plasma pack python examples/ledger --out dist/python --ctypes --no-wheel
```
