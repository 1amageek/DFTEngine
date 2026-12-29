import Foundation

public enum DFTArtifactStoreError: Error, LocalizedError, Sendable, Hashable {
    case invalidRunID(String)
    case invalidFileName(String)
    case invalidArtifactID(String)
    case pathOutsideRoot(String)
    case artifactConflict(String)
    case directoryCreationFailed(String)
    case writeFailed(String)
    case readFailed(String)
    case artifactMissing(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRunID(let value):
            return "DFT artifact run ID is unsafe: \(value)."
        case .invalidFileName(let value):
            return "DFT artifact file name is unsafe: \(value)."
        case .invalidArtifactID(let value):
            return "DFT artifact ID is unsafe: \(value)."
        case .pathOutsideRoot(let path):
            return "DFT artifact path resolves outside the configured root: \(path)."
        case .artifactConflict(let path):
            return "DFT artifact path already contains different immutable content: \(path)."
        case .directoryCreationFailed(let message):
            return "DFT artifact directory could not be created: \(message)."
        case .writeFailed(let message):
            return "DFT artifact could not be written: \(message)."
        case .readFailed(let message):
            return "DFT artifact could not be read: \(message)."
        case .artifactMissing(let path):
            return "DFT artifact is missing: \(path)."
        }
    }
}

extension DFTArtifactStoreError: DFTInputDefectReporting {
    /// The single correction for the defective input, or `nil` when no input is defective.
    public var inputCorrection: String? {
        switch self {
        case .invalidRunID:
            "provide_a_path_safe_run_id"
        case .readFailed, .artifactMissing:
            "supply_artifact_matching_reference"
        case .pathOutsideRoot:
            "correct_artifact_path"
        case .invalidFileName,
             .invalidArtifactID,
             .artifactConflict,
             .directoryCreationFailed,
             .writeFailed:
            nil
        }
    }
}
