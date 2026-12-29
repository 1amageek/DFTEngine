import Foundation

public enum DFTLogicBISTCellMappingError: Error, LocalizedError, Sendable, Hashable {
    case loaderUnavailable
    case invalidPath(String)
    case readFailed(String)
    case identityMismatch(String)
    case decodeFailed(String)
    case contentMismatch

    public var errorDescription: String? {
        switch self {
        case .loaderUnavailable:
            "Logic-BIST cell mapping loading is unavailable."
        case .invalidPath(let path):
            "Logic-BIST cell mapping path is invalid: \(path)."
        case .readFailed(let message):
            "Logic-BIST cell mapping could not be read: \(message)"
        case .identityMismatch(let path):
            "Logic-BIST cell mapping artifact identity does not match \(path)."
        case .decodeFailed(let message):
            "Logic-BIST cell mapping could not be decoded: \(message)"
        case .contentMismatch:
            "Logic-BIST inline mapping does not match its immutable mapping artifact."
        }
    }
}

extension DFTLogicBISTCellMappingError: DFTInputDefectReporting {
    /// The single correction for the defective input, or `nil` when no input is defective.
    public var inputCorrection: String? {
        switch self {
        case .loaderUnavailable:
            "provide_logic_bist_mapping_loader"
        case .invalidPath:
            "correct_logic_bist_mapping_path"
        case .readFailed, .identityMismatch:
            "supply_logic_bist_mapping_matching_reference"
        case .decodeFailed:
            "correct_logic_bist_mapping_syntax"
        case .contentMismatch:
            "correct_inline_logic_bist_mapping"
        }
    }
}
