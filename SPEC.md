# DFT timing dependency compatibility

DFTCellLibraryTimingValidator validates replacement pins against TimingCore.
A complete binding needs an explicit expected clock and uniquely resolved data,
output and clock roles. Absence of the sequential model, unavailable roles,
concrete mismatches and missing clock-to-Q timing remain distinct failures.
No role may be inferred from pin order or from the requested binding.

| Timing input | Expected validation |
|---|---|
| Complete model with matching roles and clock-to-Q arc | Validated binding |
| Missing clock binding or unresolved sequential role | Typed refusal before accepting the replacement |
| Different resolved role | Mismatch with actual and expected pin names |

DFTCellLibraryTimingValidatorTests exercises these decisions. Scan insertion,
ATPG, retained replay and CLI tests check the consumers. TimingCore owns
Liberty semantics. The validation operates on local values without changing
persistence, resource ownership or concurrent execution.

## Tool and agent responsibility

DFTEngine inserts, generates and checks test structures for the request it
receives. The agent or human chooses the test strategy.

| Decision or result | Agent or human | DFTEngine |
|---|---|---|
| Scan architecture, BIST structure, fault universe, exclusions, limits | Chooses and declares them in the request | Applies them as declared and never alters them |
| Coverage | Judges whether it is sufficient | Reports coverage with detected, untestable and aborted counts, or no coverage when the claim is unsupported |
| Undetected or untestable fault | Decides on test points, limits, exclusions or another tool | Reports the fault, its outcome and the reason |
| Failure | Decides the next request | Reports the code, entity, message and the applied limit |
| Qualification, review and approval | Owns them | Claims none |

`suggestedActions` holds at most one entry. It is present only when the entry
names the correction of one defective input: a missing, malformed or
inconsistent request field, an undefined reference, an unreadable or mismatching
artifact, an unsupported schema, format or option, or an unavailable loader for
an artifact that the request declares. For a refused limit the entry is the name
of the control, such as `atpgConfiguration.maximumExhaustiveInputCount`, without
a value.

It is empty for search results, for simulation, model, verifier and
transformation failures, for an absent process fault model or verifier, and for
a conflict between two inputs where either one may be wrong; the message then
names both inputs. `DFTInputDefectReporting` states this decision for each typed
error.

A process fault model, its verifier and an external DFT engine are separate
producers. Actions inside an external engine's result are cleared, because this
package cannot establish that they only correct input. Its other diagnostic fields
are unchanged, and the retained raw response keeps the original.

### Operations

`DFTOperation` contains exactly `scanInsertion`, `atpg` and `bist`. The CLI
commands are `capabilities`, `execute`, `import-openroad-scan`,
`convert-scan-pattern`, `compose-atpg-request` and `replay`. The capability
report lists what the engine computes; its limitations state what it does not
establish.

### Acceptance

| Condition | Test in `DFTToolResponsibilityTests` |
|---|---|
| An untestable fault returns facts and no proposal | `untestableFaultReportsFactsOnly` |
| Unsupported process semantics and a rejected pattern return facts only | `processModelFailureReportsFactsOnly` |
| A failed scan transformation returns facts only | `scanTransformFailureReportsFactsOnly` |
| A refused limit names its control and applied value | `refusedInputLimitNamesItsControl` |
| Defective artifacts name one correction | `defectiveInputsNameOneCorrection` |
| Typed errors separate input defects from facts | `typedErrorsSeparateInputDefectsFromFacts` |
| Every request issue names at most one correction | `requestIssuesNameAtMostOneCorrection` |
| Undeclared commands and options are refused | `commandLineRefusesUndeclaredEntries` |
| Actions supplied by an external engine are cleared and its facts are retained | `externalEngine` in `DFTEngineImplementationTests` |
| The operation and engine catalogs are exact | `catalogListsExecutableOperationsOnly` |
