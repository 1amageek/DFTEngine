import DFTCore

actor RecordingProcessFaultPatternVerifier: DFTProcessFaultPatternVerifying {
    nonisolated let verifierID = "fixture-independent-process-pattern-verifier"
    let accepts: Bool
    private(set) var callCount = 0

    init(accepts: Bool = true) { self.accepts = accepts }

    func validate(result: DFTProcessFaultModelResult, fault: DFTFault,
                  request: DFTRequest, configuration: DFTATPGConfiguration) async throws -> Bool {
        callCount += 1
        return accepts && result.patternBits == "11111111"
            && result.captureTiming != nil && result.modelID == "fixture-process-fault-model"
            && result.reason == "fixture model evaluated \(fault.id) for \(request.pdk.processID)"
            && fault.processFamily == "leakage" && configuration.patternLength == 8
    }
}
