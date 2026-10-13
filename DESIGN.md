# DFTEngine Design

## Purpose

Scan, ATPG and built-in self-test transformation contracts.

## Responsibility boundary

This package owns the schemas and engine protocols listed in its public products. It must remain usable without UI state and without the Xcircuite runtime.

## Non-responsibilities

- Functional synthesis
- Physical scan-chain routing
- ATE release packaging

## Dependency direction

```text
standard artifacts / canonical references
                 ↓
DFTEngine protocols and result schemas
                 ↓
native or external-tool backends
                 ↓
Xcircuite stage integration
                 ↓
DesignFlowKernel and .xcircuite artifacts
```

Backends may depend on lower-level data packages. This package must never import `Xcircuite` or `circuit-studio`.

Native backends load and identity-check canonical design, PDK, cell-library,
timing, mode-specific constraint, logic-BIST mapping, and memory-BIST mapping
artifacts through specialized protocols. Scan, scan-compression, logic-BIST,
and memory-BIST engines transform the canonical `LogicDesignSnapshot`, validate
the resulting graph and persist a new immutable snapshot.
`DFTResultSemanticVerifier` independently reopens the source and output
artifacts before a completed mutation crosses a flow or release boundary.
Functional equivalence, physical legality, external-oracle correlation and
process qualification remain separate gates. Unsupported or unavailable
semantics produce `blocked`; they are never converted into passing coverage.

Scan-compression architecture owns topology and external channel names.
Process-specific decompressor/compactor cell and pin identities belong to the
cell-library manifest. The transformer composes the two contracts without
embedding process names in the architecture layer.

Memory-BIST orchestration is separate from the logic-BIST transformer. It
consumes explicit macro port bindings plus a process-bound helper mapping,
validates the macro set and clock-domain legality, and emits canonical helper
connectivity. Standard-pattern formatting remains a format-provider
responsibility. The compact coverage IR does not carry STIL/WGL timing and
procedure semantics, while `DFTScanPatternExecutionPlan` is the
standard-neutral contract for exact realized-scan execution.

The accepted production provider keeps that responsibility in
`DFTPatternExchange`. The target owns conversion from
`DFTScanPatternExecutionPlan`, the rich model, exact validation, and the
fail-closed STIL subset codec. ATPG owns generation of that neutral plan from a
digest-verified `DFTScanImplementation`; it does not own STIL syntax. The scan
implementation is distinct from `DFTScanPlan`: the plan owns architecture
intent and estimated counts, while the implementation owns exact transformed
design identity, ordered cells, and pin/net bindings. Native semantic
verification replays exact load/capture/compare/unload behavior before
completion. Retained STIL bytes then enter an independent Icarus replay path.
The replay path derives injection locations from a retained fault universe,
checks them against a retained realized-scan contract, and emits raw
observations without importing trust policy. OpenROAD scan insertion, Yosys
functional-mode equivalence, hosted replay qualification, and
ToolQualification remain separate evidence producers. See
`docs/adr/0001-production-dft-provider.md`.

## Trust model

Kernel availability, corpus validation, oracle correlation, process-scoped qualification and release approval are distinct states. The package reports capability and evidence; Xcircuite and ToolQualification apply flow policy.

External DFT engines validate request/result identity, operation-specific
preconditions, process exit status, executable digest before and after
execution, and raw completion status. Completed mutation results use the same
artifact-backed semantic verifier as native engines. External integration does
not import ToolQualification or apply release policy.

## Artifact requirements

All outputs are immutable run artifacts with format, digest, producer metadata and the input design/PDK revision needed to reproduce the result.

DFT engines return the domain-owned `DFTResult` directly through the Foundation
`Engine` protocol. `DFTResult` directly provides artifacts, evidence, and
diagnostics. Artifact stores are idempotent for byte-identical writes and reject
conflicting replacements.

## Exact Timing Dependency Adoption

[Package.swift](Package.swift) owns the exact dependency revisions shared with
Xcircuite. This closure adopts verified TimingEngine source contracts, including
[TimingCore strict source characterization](../TimingEngine/Sources/TimingCore/DESIGN.md),
and the verified standard-format dependency closure. It preserves this package's
domain source bytes; it does not claim dependency source or behavior is unchanged.
Manifest inspection checks every exact pin before the composing host resolves,
compiles and exercises the consumed products. Process qualification remains a
separate owner contract.

## Exact PDK Identity Dependency Adoption

[Package.swift](Package.swift) owns the exact revisions consumed by this package.
This adoption consumes the updated PDKCore product directly or transitively.
[Checked PDK identity values](../PDKKit/Sources/PDKCore/Identity/DESIGN.md)
and their immutable schema-2 representation remain owned by the lower contract.
Manifest discovery/exact loading remains owned by
[PDKDiscovery](../PDKKit/Sources/PDKDiscovery/ManifestLoading/DESIGN.md).
Transitive revisions must agree with the composing Xcircuite graph without overrides.
This dependency change preserves this package's domain implementation; lower
behavioral evidence and host identity/provenance tests establish the consumed
contract, not process qualification or unexecuted domain test coverage.

## Verification and Change Impact

The package manifest consumes the [CoreSpice host deployment contract](../CoreSpice/DESIGN.md#responsibilities-and-boundaries) through its exact dependency closure. Changes to that contract require resolution and affected host-product verification.

## Actual-Cell Host Contract Adoption

This package adopts exact LogicDesign/TimingEngine/PhysicalDesignEngine host
contracts through Package.swift. Foundation encoding of retained logical values
is explicitly supplied by LogicDesignSerialization. Retained draft designs are
not reinterpreted as checked actual-cell netlists or functional proofs. Domain
algorithms and qualification policy remain unchanged; timeout-bounded host tests
verify the consumed execution paths. No local override enters release metadata.
