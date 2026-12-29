/// Resolves the correction codes attached to DFT diagnostics.
public enum DFTInputCorrection {
    /// Returns at most one correction, taken from the input defect that `error` reports.
    public static func actions(for error: any Error) -> [String] {
        guard let correction = (error as? any DFTInputDefectReporting)?.inputCorrection else {
            return []
        }
        return [correction]
    }
}
