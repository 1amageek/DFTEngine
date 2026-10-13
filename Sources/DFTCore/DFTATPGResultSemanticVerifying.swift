import LogicIR
import LogicDesignSerialization

public protocol DFTATPGResultSemanticVerifying: Sendable {
    func validate(
        _ result: DFTResult,
        for request: DFTRequest,
        design: LogicDesignSnapshot,
        scanImplementation: DFTScanImplementation?
    ) async throws
}
