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
