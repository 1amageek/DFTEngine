import DFTCore
import LogicIR
import LogicDesignSerialization

public struct ExhaustiveRealizedScanATPGSearcher: RealizedScanATPGSearching {
    public init() {}

    public func search(
        snapshot: LogicDesignSnapshot,
        faults: [DFTFault],
        configuration: DFTATPGConfiguration,
        architecture: DFTScanArchitecture?,
        implementation: DFTScanImplementation,
        implementationDigest: String,
        sequentialSimulator: any GateLevelSequentialSimulating
    ) throws -> RealizedScanATPGSearchResult {
        guard let architecture else {
            throw GateLevelATPGError.scanExecutionUnsupported(
                "a scan architecture is required"
            )
        }
        guard architecture.compression?.enabled != true else {
            throw GateLevelATPGError.scanExecutionUnsupported(
                "compressed scan requires a qualified compression model"
            )
        }
        guard architecture.clocks.count == 1,
              let clock = architecture.clocks.first,
              Set(architecture.domains.map(\.clockID)) == Set([clock.id]) else {
            throw GateLevelATPGError.scanExecutionUnsupported(
                "the native profile requires one rising-edge scan clock domain"
            )
        }
        let clockPeriodPicoseconds = clock.periodNanoseconds * 1_000
        guard clock.periodNanoseconds.isFinite,
              clockPeriodPicoseconds.isFinite,
              clockPeriodPicoseconds > 1,
              clockPeriodPicoseconds <= Double(Int64.max) else {
            throw GateLevelATPGError.scanExecutionUnsupported(
                "the scan clock period cannot be represented exactly enough in picoseconds"
            )
        }
        guard faults.allSatisfy({
            $0.family == .stuckAt && $0.stuckAtValue != nil
        }) else {
            throw GateLevelATPGError.scanExecutionUnsupported(
                "the native realized-scan profile currently supports stuck-at faults only"
            )
        }
        guard let gate = snapshot.gate,
              let module = gate.modules.first(where: {
                  $0.name == gate.topModuleName
              }) else {
            throw GateLevelATPGError.gateDesignMissing
        }
        try RealizedScanPatternSimulator().validate(
            implementation,
            architecture: architecture,
            snapshot: snapshot,
            module: module,
            configuration: configuration
        )
        let clockPortName = try RealizedScanPatternSimulator().realizedClockPortName(
            implementation: implementation,
            module: module
        )
        let excludedSignals = Set(
            [
                clock.signalName,
                clockPortName,
                architecture.scanEnableSignal,
                architecture.testModeSignal,
            ]
                + architecture.resets.map(\.signalName)
                + implementation.chains.map(\.scanInSignal)
        )
        let functionalInputs = module.ports
            .filter {
                $0.direction == .input && !excludedSignals.contains($0.name)
            }
            .sorted { $0.name < $1.name }
        let elements = implementation.chains.flatMap(\.elements)
        let exhaustiveBitCount = elements.count + functionalInputs.count
        let inputLimit = configuration.maximumExhaustiveInputCount ?? 16
        guard exhaustiveBitCount <= inputLimit,
              exhaustiveBitCount < Int.bitWidth - 1 else {
            throw GateLevelATPGError.inputWidthExceedsLimit(
                count: exhaustiveBitCount,
                limit: inputLimit
            )
        }
        let candidateCount = 1 << exhaustiveBitCount
        let inactiveControls = inactiveSequentialControls(
            module: module,
            configuration: configuration
        )
        var outcomes: [DFTFaultOutcome] = []
        var patterns: [DFTTestPattern] = []
        var executions: [DFTScanPatternExecution] = []
        var diagnostics: [DFTDiagnostic] = [
            DFTDiagnostic(
                severity: .info,
                code: "DFT_REALIZED_SCAN_ATPG_ENABLED",
                message: "ATPG is bound to \(implementation.chains.count) retained scan chain(s) and \(elements.count) exact scan element(s)."
            )
        ]
        var abortedCount = 0
        var untestableCount = 0

        for fault in faults {
            try Task.checkCancellation()
            if patterns.count >= configuration.maximumPatternCount {
                abortedCount += 1
                outcomes.append(DFTFaultOutcome(
                    faultID: fault.id,
                    status: .aborted,
                    reason: "pattern budget exhausted before a realized-scan pattern was allocated"
                ))
                continue
            }
            let detected = try detectionCandidate(
                for: fault,
                candidateCount: candidateCount,
                exhaustiveBitCount: exhaustiveBitCount,
                elements: elements,
                functionalInputs: functionalInputs,
                inactiveControls: inactiveControls,
                clockPortName: clockPortName,
                architecture: architecture,
                implementation: implementation,
                snapshot: snapshot,
                configuration: configuration,
                simulator: sequentialSimulator
            )
            guard let detected else {
                untestableCount += 1
                outcomes.append(DFTFaultOutcome(
                    faultID: fault.id,
                    status: .untestable,
                    reason: "no exhaustive realized-scan state and functional-input assignment exposed the fault"
                ))
                diagnostics.append(DFTDiagnostic(
                    severity: .warning,
                    code: "DFT_REALIZED_SCAN_FAULT_UNTESTABLE",
                    message: "No realized-scan detecting pattern was found for \(fault.id).",
                    entity: fault.id,
                    suggestedActions: [
                        "review_scan_observability",
                        "add_test_points",
                        "increase_exhaustive_scan_limit",
                    ]
                ))
                continue
            }
            let patternID = "pattern-\(patterns.count + 1)"
            patterns.append(DFTTestPattern(
                id: patternID,
                bits: compactPatternBits(
                    assignment: detected.assignment,
                    exhaustiveBitCount: exhaustiveBitCount,
                    length: configuration.patternLength
                ),
                faultIDs: [fault.id]
            ))
            executions.append(DFTScanPatternExecution(
                id: patternID,
                faultIDs: [fault.id],
                chains: try stimuli(
                    implementation: implementation,
                    candidate: detected
                ),
                capture: DFTScanCapture(
                    primaryInputs: detected.captureInputs,
                    expectedPrimaryOutputs:
                        detected.captureOutputs
                )
            ))
            outcomes.append(DFTFaultOutcome(
                faultID: fault.id,
                status: .detected,
                patternID: patternID,
                reason: "detected by serial load, functional capture and observable serial unload comparison"
            ))
        }
        diagnostics.append(DFTDiagnostic(
            severity: .info,
            code: "DFT_REALIZED_SCAN_ATPG_COMPLETED",
            message: "Evaluated up to \(candidateCount) exact scan-state and functional-input assignment(s) per fault."
        ))
        return RealizedScanATPGSearchResult(
            outcomes: outcomes,
            patterns: patterns,
            diagnostics: diagnostics,
            abortedCount: abortedCount,
            untestableCount: untestableCount,
            executionPlan: DFTScanPatternExecutionPlan(
                scanImplementationDigest: implementationDigest,
                transformedDesignDigest: implementation
                    .transformedDesignDigest,
                clockSignal: clockPortName,
                clockPeriodPicoseconds: UInt64(
                    clockPeriodPicoseconds.rounded()
                ),
                scanEnableSignal: architecture.scanEnableSignal,
                testModeSignal: architecture.testModeSignal,
                patterns: executions
            )
        )
    }

    private func detectionCandidate(
        for fault: DFTFault,
        candidateCount: Int,
        exhaustiveBitCount: Int,
        elements: [DFTScanElementBinding],
        functionalInputs: [RTLPort],
        inactiveControls: [String: Bool],
        clockPortName: String,
        architecture: DFTScanArchitecture,
        implementation: DFTScanImplementation,
        snapshot: LogicDesignSnapshot,
        configuration: DFTATPGConfiguration,
        simulator: any GateLevelSequentialSimulating
    ) throws -> RealizedScanDetectionCandidate? {
        guard let module = snapshot.gate?.modules.first(where: {
            $0.name == snapshot.gate?.topModuleName
        }) else {
            throw GateLevelATPGError.gateDesignMissing
        }
        for assignment in 0..<candidateCount {
            try Task.checkCancellation()
            let initialState = Dictionary(
                uniqueKeysWithValues: elements.enumerated().map {
                    index, element in
                    (
                        element.outputNetID,
                        (assignment & (1 << index)) != 0
                    )
                }
            )
            var inputs: [String: Bool] = [:]
            for port in module.ports where port.direction == .input {
                inputs[port.name] = false
            }
            for (index, port) in functionalInputs.enumerated() {
                inputs[port.name] = (
                    assignment & (1 << (elements.count + index))
                ) != 0
            }
            for (name, value) in inactiveControls {
                inputs[name] = value
            }
            inputs[architecture.scanEnableSignal] = false
            inputs[architecture.testModeSignal] = true
            inputs[clockPortName] = true
            for chain in implementation.chains {
                inputs[chain.scanInSignal] = false
            }
            let loadBits = Dictionary(uniqueKeysWithValues: implementation.chains.map { chain in
                (chain.chainID, binaryString(chain.elements.reversed().map {
                    initialState[$0.outputNetID] == true
                }))
            })
            let replay = RealizedScanPatternSimulator()
            let good = try replay.simulate(
                snapshot: snapshot, implementation: implementation, clockSignal: clockPortName,
                loadBits: loadBits, primaryInputs: inputs, fault: nil,
                configuration: configuration, simulator: simulator
            )
            let faulty = try replay.simulate(
                snapshot: snapshot, implementation: implementation, clockSignal: clockPortName,
                loadBits: loadBits, primaryInputs: inputs, fault: fault,
                configuration: configuration, simulator: simulator
            )
            if good.capture != faulty.capture || good.unload != faulty.unload {
                return RealizedScanDetectionCandidate(
                    assignment: assignment,
                    initialState: initialState,
                    captureInputs: inputs,
                    captureOutputs: good.capture,
                    unloadByChainID: good.unload
                )
            }
        }
        return nil
    }

    private func stimuli(
        implementation: DFTScanImplementation,
        candidate: RealizedScanDetectionCandidate
    ) throws -> [DFTScanChainStimulus] {
        try implementation.chains.map { chain in
            let outputNetIDs = chain.elements.map(\.outputNetID)
            guard let unload = candidate.unloadByChainID[chain.chainID] else {
                throw GateLevelATPGError.scanImplementationMismatch("serial simulation omitted a chain")
            }
            return DFTScanChainStimulus(
                chainID: chain.chainID,
                scanInSignal: chain.scanInSignal,
                scanOutSignal: chain.scanOutSignal,
                elementOutputNetIDs: outputNetIDs,
                loadBits: binaryString(outputNetIDs.reversed().map {
                    candidate.initialState[$0] == true
                }),
                expectedUnloadBits: unload
            )
        }
    }

    private func inactiveSequentialControls(
        module: GateModule,
        configuration: DFTATPGConfiguration
    ) -> [String: Bool] {
        var portsByID: [String: RTLPort] = [:]
        for port in module.ports where portsByID[port.id] == nil {
            portsByID[port.id] = port
        }
        var portByNetID: [String: RTLPort] = [:]
        for binding in module.portBindings {
            guard portByNetID[binding.netID] == nil,
                  let port = portsByID[binding.portID] else {
                continue
            }
            portByNetID[binding.netID] = port
        }
        var assignments: [String: Bool] = [:]
        for cell in module.cells {
            guard let contract = configuration.sequentialCellContracts.first(
                where: { $0.matches(cellType: cell.type) }
            ) else {
                continue
            }
            for pinName in contract.resetPinNames {
                guard let netID = cell.pins.first(where: {
                    $0.name == pinName
                })?.netID, let port = portByNetID[netID] else {
                    continue
                }
                assignments[port.name] = contract.resetPolarity == .activeLow
            }
            for pinName in contract.setPinNames {
                guard let netID = cell.pins.first(where: {
                    $0.name == pinName
                })?.netID, let port = portByNetID[netID] else {
                    continue
                }
                assignments[port.name] = contract.setPolarity == .activeLow
            }
        }
        return assignments
    }

    private func compactPatternBits(
        assignment: Int,
        exhaustiveBitCount: Int,
        length: Int
    ) -> String {
        var bits = Array(repeating: "0", count: length)
        for index in 0..<min(exhaustiveBitCount, length) {
            bits[index] = (assignment & (1 << index)) == 0 ? "0" : "1"
        }
        return bits.joined()
    }

    private func binaryString<Values: Sequence>(
        _ values: Values
    ) -> String where Values.Element == Bool {
        values.map { $0 ? "1" : "0" }.joined()
    }
}

private struct RealizedScanDetectionCandidate {
    var assignment: Int
    var initialState: [String: Bool]
    var captureInputs: [String: Bool]
    var captureOutputs: [String: Bool]
    var unloadByChainID: [String: String]
}
