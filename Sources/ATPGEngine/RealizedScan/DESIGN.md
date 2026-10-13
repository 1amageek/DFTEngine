# RealizedScan

## Purpose and Scope
Parent: [ATPGEngine](../DESIGN.md). No children. Execute exact serial scan cycles.

## Responsibilities and Boundaries
Validate retained chain topology and clock connectivity, drive serial load,
capture and unload, and return observable comparisons. Search allocation and
standard pattern serialization belong to callers.

## Related Designs
| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [ATPGEngine](../DESIGN.md) | parent | Simulator injection | Search and replay | No internal-state detection |
| [DFTEngine](../../../DESIGN.md) | depends on | Fixed serial profile | Authoritative cycle contract | Preserve STIL comparison timing |

## Architecture
```text
exact topology + load bits + capture inputs
  -> low/high serial cycles -> GateLevelSequentialSimulating
  -> capture outputs + serial output bits
```

## Contracts and Invariants
The package's Realized Scan and Independent Replay Contract owns profile and
cycle ordering. This component never installs desired state directly. It drives
all observed shift edges, applies the fault throughout execution, and bounds
cycle storage by realized chain length with checked integer arithmetic.

## Verification and Change Impact
The parent behavioral tests cover unequal chains, serial controls, wrong clock
and period, and incorrect unload expectations. Changes require neutral-to-STIL
and independent process replay consistency checks.
