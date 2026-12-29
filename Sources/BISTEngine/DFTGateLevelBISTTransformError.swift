import Foundation
import DFTCore

public enum DFTGateLevelBISTTransformError: Error, LocalizedError, Sendable, Hashable {
    case unsupportedKind(DFTBISTKind)
    case gateDesignMissing
    case topModuleMissing(String)
    case clockNetMissing(String)
    case controlSignalConflict(String)
    case targetBindingsMissing
    case cellMappingMissing
    case cellMappingInvalid(String)
    case targetSetMismatch
    case duplicateTargetBinding(String)
    case targetInstanceMissing(String)
    case pinMissing(instance: String, pin: String)
    case pinDirectionInvalid(instance: String, pin: String)
    case pinNetMissing(instance: String, pin: String)
    case netMissing(String)
    case generatedNameCollision(String)
    case targetPinSetEmpty(String)
    case transformedDesignInvalid(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedKind(let kind):
            return "Native canonical BIST transformation does not support \(kind.rawValue) targets."
        case .gateDesignMissing:
            return "Canonical BIST transformation requires a gate-level LogicDesignSnapshot."
        case .topModuleMissing(let name):
            return "Gate design does not contain top module \(name)."
        case .clockNetMissing(let name):
            return "BIST clock signal \(name) is not connected to a canonical gate net."
        case .controlSignalConflict(let name):
            return "BIST control signal \(name) conflicts with an existing non-input port."
        case .targetBindingsMissing:
            return "Canonical logic BIST requires explicit target input/output pin bindings."
        case .cellMappingMissing:
            return "Canonical logic BIST requires a process-bound helper-cell mapping."
        case .cellMappingInvalid(let reason):
            return "Canonical logic BIST helper-cell mapping is invalid: \(reason)."
        case .targetSetMismatch:
            return "Logic BIST target instances do not exactly match the bound target instances."
        case .duplicateTargetBinding(let name):
            return "BIST target instance \(name) is bound more than once."
        case .targetInstanceMissing(let name):
            return "BIST target instance \(name) does not exist in the top gate module."
        case .pinMissing(let instance, let pin):
            return "BIST target \(instance) does not contain pin \(pin)."
        case .pinDirectionInvalid(let instance, let pin):
            return "BIST target pin \(instance).\(pin) has an incompatible direction."
        case .pinNetMissing(let instance, let pin):
            return "BIST target pin \(instance).\(pin) is not connected to a canonical net."
        case .netMissing(let name):
            return "BIST transformation could not resolve net \(name)."
        case .generatedNameCollision(let name):
            return "BIST transformation generated a name that collides with \(name)."
        case .targetPinSetEmpty(let instance):
            return "BIST target \(instance) must bind at least one pattern input and one response output."
        case .transformedDesignInvalid(let message):
            return "Transformed BIST gate design failed validation: \(message)"
        }
    }
}

extension DFTGateLevelBISTTransformError: DFTInputDefectReporting {
    /// The single correction for the defective input, or `nil` when no input is defective.
    public var inputCorrection: String? {
        switch self {
        case .unsupportedKind:
            "select_supported_bist_kind"
        case .gateDesignMissing:
            "provide_canonical_gate_design"
        case .topModuleMissing:
            "correct_top_design_name"
        case .clockNetMissing:
            "correct_bist_clock_signal"
        case .targetBindingsMissing, .targetPinSetEmpty:
            "declare_bist_target_pin_bindings"
        case .cellMappingMissing:
            "attach_logic_bist_cell_mapping"
        case .cellMappingInvalid:
            "correct_logic_bist_cell_mapping"
        case .targetSetMismatch, .targetInstanceMissing:
            "correct_bist_target_instances"
        case .duplicateTargetBinding:
            "remove_duplicate_bist_target_binding"
        case .pinMissing, .pinDirectionInvalid:
            "correct_bist_target_pin_binding"
        case .controlSignalConflict,
             .pinNetMissing,
             .netMissing,
             .generatedNameCollision,
             .transformedDesignInvalid:
            nil
        }
    }
}
