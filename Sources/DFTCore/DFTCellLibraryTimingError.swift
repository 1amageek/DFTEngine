import Foundation

public enum DFTCellLibraryTimingError: Error, LocalizedError, Sendable, Hashable {
    case loaderUnavailable
    case bindingGroupMissing(String)
    case timingCellMissing(bindingID: String, cellName: String)
    case requiredPinMissing(bindingID: String, pinName: String)
    case sequentialModelMissing(bindingID: String, cellName: String)
    case sequentialPinsUnavailable(bindingID: String, cellName: String)
    case sequentialPinMismatch(bindingID: String, expected: String, actual: String)
    case clockToQArcMissing(bindingID: String, cellName: String)

    public var errorDescription: String? {
        switch self {
        case .loaderUnavailable:
            return "DFT cell timing library loading is unavailable for this execution path."
        case .bindingGroupMissing(let bindingID):
            return "DFT binding \(bindingID) has no legal replacement group."
        case .timingCellMissing(let bindingID, let cellName):
            return "DFT binding \(bindingID) has no timing cell named \(cellName)."
        case .requiredPinMissing(let bindingID, let pinName):
            return "DFT binding \(bindingID) requires timing pin \(pinName), but the timing cell does not provide it."
        case .sequentialModelMissing(let bindingID, let cellName):
            return "DFT binding \(bindingID) timing cell \(cellName) has no sequential model."
        case .sequentialPinsUnavailable(let bindingID, let cellName):
            return "DFT binding \(bindingID) cannot resolve all sequential pin roles for \(cellName)."
        case .sequentialPinMismatch(let bindingID, let expected, let actual):
            return "DFT binding \(bindingID) sequential pin mismatch: expected \(expected), got \(actual)."
        case .clockToQArcMissing(let bindingID, let cellName):
            return "DFT binding \(bindingID) timing cell \(cellName) has no clock-to-Q arc."
        }
    }
}

extension DFTCellLibraryTimingError: DFTInputDefectReporting {
    /// The single correction for the defective input, or `nil` when no input is defective.
    public var inputCorrection: String? {
        switch self {
        case .loaderUnavailable:
            "provide_timing_library_loader"
        case .bindingGroupMissing:
            "declare_legal_replacement_group"
        case .timingCellMissing, .requiredPinMissing, .sequentialModelMissing, .clockToQArcMissing:
            "supply_timing_library_covering_cell_bindings"
        case .sequentialPinsUnavailable, .sequentialPinMismatch:
            nil
        }
    }
}
