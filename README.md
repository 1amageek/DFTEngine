# DFTEngine

DFTEngine provides scan insertion, ATPG, BIST, pattern exchange, and DFT evidence
without owning canonical design persistence.

## Responsibility

| DFTEngine owns | DFTEngine does not own |
|---|---|
| DFT requests, design transforms, coverage, patterns, and diagnostics | Logic/physical canonical state persistence |
| Native scan, ATPG, and BIST algorithms | Flow orchestration, approval, or promotion |
| Immutable raw artifacts and independent-oracle correlation contracts | Tool qualification or release authorization |
| External tool provider boundary | Silent fallback from unavailable production tools |

`DFTDesignDatabaseIntegration` persists validated DFT state and exact source bindings.
Execution and coverage verdicts remain evidence dispatched by Xcircuite FlowRuntime.

## Public products

| Product group | Role |
|---|---|
| `DFTCore` | DFT IR, requests, results, and diagnostics |
| `ScanInsertion`, `ATPGEngine`, `BISTEngine` | Domain algorithms |
| `DFTPatternExchange` | Pattern interchange |
| `DFTExternalTools` | External provider boundary |
| `DFTEngine`, `dft-engine` | High-level API and CLI |

## Start here

```bash
swift build
swift run dft-engine --help
```

## Documentation

- [Detailed DFT and CLI reference](docs/reference.md)
- [Production provider ADR](docs/adr/0001-production-dft-provider.md)
- [Design](DESIGN.md)
- [Current work](REMAINING_TASKS.md)
