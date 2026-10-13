# ATPGEngine

## Purpose and Scope
Parent: [DFTEngine](../../DESIGN.md). Child: [RealizedScan](RealizedScan/DESIGN.md).
Own bounded fault search and independent replay through existing simulator protocols.

## Responsibilities and Boundaries
Generate patterns and replay detected observations. Artifact admission belongs to
DFTCore. Pattern syntax belongs to DFTPatternExchange. Trust belongs to consumers.

## Related Designs
| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [DFTEngine](../../DESIGN.md) | parent | Replay and process contracts | Package composition | No qualification claim |
| [RealizedScan](RealizedScan/DESIGN.md) | child | Serial execution | Bounded native simulation | Exact retained topology |

## Architecture
```text
fault search -> injected simulator -> detected patterns
retained patterns -> independent verifier -> observed detection or typed refusal
```

## Contracts and Invariants
The parent owns the fixed profile. Detected outcomes require actual observable
differences. Independent process verifier injection remains explicit and executed.

## Verification and Change Impact
[DFTEngineImplementationTests](../../Tests/DFTEngineTests/DFTEngineImplementationTests.swift)
owns success, counterexamples, library replay and injected process semantics.
Changes affect DFTCore semantic admission and actual CLI/host consumers.
