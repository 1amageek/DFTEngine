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

## Realized Scan and Independent Replay Contract

[ATPGEngine](Sources/ATPGEngine/DESIGN.md) owns bounded search and replay;
its [RealizedScan](Sources/ATPGEngine/RealizedScan/DESIGN.md) child owns serial cycles.

ATPG owns bounded search and serial pattern execution. DFTCore owns retained
artifact admission; it independently loads the exact process-bound cell manifest
and Liberty timing library before reconstructing sequential replay contracts.
Inline contracts cannot override a supplied library. The original request remains
the execution identity; reconstructed contracts are local verifier inputs.

```text
realized chain / cell library / architecture
    -> serial load with scan enable asserted
    -> functional capture on the exact rising clock
    -> serial unload with observable scan-output comparisons
    -> retained JSON plan -> STIL cycles -> optional independent process replay
```

Serial execution drives low/high clock levels for every cycle and observes outputs
before the rising update, matching the existing STIL compare event. Unequal chains
are loaded with leading zero padding; unload comparisons end at each chain's
length. Search and replay apply a fault throughout load, capture and unload.
Neither path installs the desired scan state directly or treats an internal state
difference as detection. Replay binds clock signal, representable integer period,
chain order, controls and cell pin/net connectivity to exact retained inputs.
Unsupported compression, multiple clocks, non-rising cells and oversized exhaustive
spaces retain their existing typed refusal contracts. Work is bounded by the
configured exhaustive bits, fault count, pattern count and realized chain lengths;
each candidate and replay boundary checks cancellation.

Process-specific detected results require a real injected
DFTProcessFaultPatternVerifying implementation at independent semantic replay.
The verifier identity must match the retained outcome and differ from its model;
the verifier is executed again against the exact retained DFTProcessFaultModelResult,
pattern and capture timing, including the original model reason. Completed
process-specific outcomes without that original value are refused.
Decoded identities alone cannot authorize completion. Existing custom
DFTATPGResultSemanticVerifying injection remains supported.

DefaultDFTEngine and the actual CLI supply the existing memory mapping loader to
the memory-BIST backend. BIST completion establishes canonical structural
transformation, not behavioral macro qualification. Host adoption uses the same
public loader injection contract. Artifact owners explicitly close read sessions;
stores remain actor-isolated and immutable/idempotent.

Tests must reject wrong clock/period, incorrect serial expectation, changed chain
connectivity and absent/rejecting process verifier, and execute library-derived
reset/set replay plus both logic and memory BIST through the actual CLI. Valid
zero-hold Liberty fixtures contain an explicit hold table; omitted hold data is
unmeasured and never synthesized into a measurement. Stage III evidence is
separate from process qualification and genuine release authorization.

### Host Process Adoption

ProcessDFTExternalToolRunner and the Icarus replay provider require caller-owned
maximumOutputByteCount and cleanupTimeoutSeconds. The actual replay CLI requires
the corresponding flags. Successful and failed capture preserves raw bytes;
lower TimedProcessError remains typed with its primary cause and any live cleanup
handle. A failed process never produces completed domain evidence. Library callers
retain that handle for explicit joined close. The terminal CLI follows the
[Timing oracle ownership contract](../TimingEngine/Sources/OpenSTAOracleAdapter/OpenSTAOracleAdapter.swift):
it retains and retries the handle using its validated cleanup budget, emits
cleanup-pending observations, and exits only after cleanup confirmation. This OS
failure state cannot promise bounded CLI termination. Invocation-owned temporary
files are not removed while cleanup is pending.
Every Icarus invocation rechecks executable identity on both success and failure.
Failure-side identity drift or read failure emits a separate structured stderr
diagnostic and leaves the original typed process failure, bytes and live owner
unchanged. With pending cleanup, this is a failure-time observation, not evidence
that terminal executable identity has been verified after process shutdown.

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
[Checked PDK identity values](../../Foundation/PDKKit/Sources/PDKCore/Identity/DESIGN.md)
and their immutable schema-2 representation remain owned by the lower contract.
Manifest discovery/exact loading remains owned by
[PDKDiscovery](../../Foundation/PDKKit/Sources/PDKDiscovery/ManifestLoading/DESIGN.md).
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

## Final Foundation Floor Compatibility

The exact selectors in [Package.swift](Package.swift) adopt the final Foundation,
LogicDesign, PDK and Timing floor on Native Swift 6.4. Production source, tests and
declared profiles remain byte-identical to the realized-scan candidate. The existing
104-method evidence remains valid under unchanged domain premises. Compatibility
is checked through a fresh immutable scan output consumed by ATPG and STIL exchange,
plus the digest-bound library-derived independent replay path. Scan IDs or decoded
coverage alone do not establish fault detection. Existing byte budgets, typed
failures, realized serial state control and the pending-owner evidence limitation
remain unchanged. This check does not establish another platform, qualification or
release authority; cumulative integration remains system-owned.

## Published logic dependencies

Use the public LogicDesign graph and the identical source selectors used by
the published TimingEngine revision. Keep the independent package and direct
product boundaries. Verify resolved checkout identities, retained scan semantics,
ATPG, STIL conversion, CLI failures and external tool ownership. A passing DFT
run is local to this graph. Xcircuite must resolve the same graph before
consuming the revision as integration evidence.
