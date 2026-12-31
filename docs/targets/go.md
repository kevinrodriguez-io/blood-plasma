# Go Target (`cgo` & `purego`)

- **Generators:** [`pkg/plasma/gen_go.blood`](../../pkg/plasma/gen_go.blood), [`pkg/plasma/gen_go_purego.blood`](../../pkg/plasma/gen_go_purego.blood)
- **Output layout:** `go.mod`, `<pfx>.h`, `<pfx>.go`

## Backends

| Backend | Flag | Highlights |
|---|---|---|
| **`cgo`** *(default)* | — | Thin `cgo` wrapper with pthread (POSIX) / FLS (Windows) TLS thread lifecycle management; tested with `go vet` and `go test -race` in CI |
| **`purego`** | `--purego` | Cgo-free dynamic loading (`CGO_ENABLED=0`) via `purego` (default version `v0.8.4`) |

## Key Features

- Idiomatic `(T, error)` return signatures for Blood `fails { E }`.
- `io.Closer` for object handles.
- Zero-copy slice pointers for Tier 1 `@repr(C)` arrays.
- Standard-library types: `[16]byte` (UUID), `*url.URL`, `time.Duration`, `time.Time`, `map[K]V`, `map[T]struct{}` (Set), and generic `PlasmaTupleN`.
- Godoc `//` comments preserved from Blood source.

## Packaging

```sh
plasma pack go examples/ledger --out dist/go --go-module example.com/ledger
plasma pack go examples/ledger --out dist/go --purego
```
