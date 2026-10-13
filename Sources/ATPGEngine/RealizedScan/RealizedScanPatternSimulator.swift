import DFTCore
import LogicIR
import LogicDesignSerialization

struct RealizedScanPatternSimulator {
    func simulate(
        snapshot: LogicDesignSnapshot, implementation: DFTScanImplementation,
        clockSignal: String, loadBits: [String: String], primaryInputs: [String: Bool],
        fault: DFTFault?, configuration: DFTATPGConfiguration,
        simulator: any GateLevelSequentialSimulating
    ) throws -> (capture: [String: Bool], unload: [String: String]) {
        try Task.checkCancellation()
        let shiftCount = implementation.chains.map { $0.elements.count }.max() ?? 0
        guard shiftCount > 0, shiftCount <= (Int.max - 2) / 4,
              Set(loadBits.keys) == Set(implementation.chains.map(\.chainID)),
              implementation.chains.allSatisfy({ chain in
                  guard let bits = loadBits[chain.chainID] else { return false }
                  return bits.count == chain.elements.count && bits.allSatisfy { $0 == "0" || $0 == "1" }
              }), primaryInputs[clockSignal] == true,
              primaryInputs[implementation.scanEnableSignal] == false,
              primaryInputs[implementation.testModeSignal] == true else {
            throw GateLevelATPGError.scanImplementationMismatch("incomplete serial stimulus or capture controls")
        }
        let bitsByChain = loadBits.mapValues { Array($0.utf8) }
        var cycles: [[String: Bool]] = []
        func appendCycle(scanEnabled: Bool, serialIndex: Int?) throws {
            var inputs = primaryInputs
            inputs[implementation.scanEnableSignal] = scanEnabled
            inputs[implementation.testModeSignal] = true
            for chain in implementation.chains {
                guard let bits = bitsByChain[chain.chainID] else {
                    throw GateLevelATPGError.scanImplementationMismatch("serial load omitted a chain")
                }
                // Shorter chains finish loading on the same final rising edge.
                let bitIndex = (serialIndex ?? -1) - (shiftCount - bits.count)
                inputs[chain.scanInSignal] = serialIndex != nil && bitIndex >= 0 && bitIndex < bits.count
                    ? bits[bitIndex] == 49 : false
            }
            inputs[clockSignal] = false
            cycles.append(inputs)
            inputs[clockSignal] = true
            cycles.append(inputs)
        }
        for index in 0..<shiftCount { try appendCycle(scanEnabled: true, serialIndex: index) }
        let captureIndex = cycles.count + 1
        try appendCycle(scanEnabled: false, serialIndex: nil)
        let unloadStart = cycles.count
        for _ in 0..<shiftCount { try appendCycle(scanEnabled: true, serialIndex: nil) }
        // A full serial load establishes state; requested state is never installed.
        let result = try simulator.simulate(
            snapshot: snapshot, inputCycles: cycles, initialState: [:], fault: fault,
            sequentialContracts: configuration.sequentialCellContracts
        )
        guard result.observedValues.count == cycles.count else {
            throw GateLevelATPGError.scanImplementationMismatch("simulator omitted serial observations")
        }
        var unload: [String: String] = [:]
        for chain in implementation.chains {
            var bits = ""
            for index in 0..<chain.elements.count {
                guard let value = result.observedValues[unloadStart + index * 2 + 1][chain.scanOutSignal] else {
                    throw GateLevelATPGError.scanImplementationMismatch("scan output is not observable")
                }
                bits.append(value ? "1" : "0")
            }
            unload[chain.chainID] = bits
        }
        return (result.observedValues[captureIndex], unload)
    }

    func realizedClockPortName(
        implementation: DFTScanImplementation,
        module: GateModule
    ) throws -> String {
        let clockNetIDs = Set(
            implementation.chains.flatMap(\.elements).map(\.clockNetID)
        )
        guard clockNetIDs.count == 1,
              let clockNetID = clockNetIDs.first else {
            throw GateLevelATPGError.scanImplementationMismatch(
                "the realized scan clock is not bound to one top-level input"
            )
        }
        let inputPortIDs = Set(
            module.ports.filter { $0.direction == .input }.map(\.id)
        )
        let clockPortIDs = module.portBindings.compactMap {
            $0.netID == clockNetID && inputPortIDs.contains($0.portID)
                ? $0.portID
                : nil
        }
        guard clockPortIDs.count == 1,
              let portName = module.ports.first(where: {
                  $0.id == clockPortIDs[0]
              })?.name else {
            throw GateLevelATPGError.scanImplementationMismatch(
                "the realized scan clock is not bound to one top-level input"
            )
        }
        return portName
    }

    func validate(
        _ implementation: DFTScanImplementation,
        architecture: DFTScanArchitecture,
        snapshot: LogicDesignSnapshot,
        module: GateModule,
        configuration: DFTATPGConfiguration
    ) throws {
        guard architecture.clocks.count == 1, let clock = architecture.clocks.first,
              Set(architecture.domains.map(\.clockID)) == Set([clock.id]),
              architecture.compression?.enabled != true else {
            throw GateLevelATPGError.scanExecutionUnsupported("serial execution requires one uncompressed clock domain")
        }
        let snapshotDigest = try LogicDesignSnapshotCodec.digest(snapshot)
        guard implementation.architectureName == architecture.name,
              implementation.transformedDesignDigest == snapshotDigest,
              implementation.scanEnableSignal == architecture.scanEnableSignal,
              implementation.testModeSignal == architecture.testModeSignal else {
            throw GateLevelATPGError.scanImplementationMismatch(
                "architecture or transformed-design identity differs"
            )
        }
        let expectedChainCount = architecture.domains.reduce(0) {
            $0 + $1.chainCount
        }
        guard implementation.chains.count == expectedChainCount,
              !implementation.chains.isEmpty else {
            throw GateLevelATPGError.scanImplementationMismatch(
                "realized chain count differs from the declared architecture"
            )
        }
        let netIDs = Set(module.nets.map(\.id))
        let portsByID = Dictionary(
            uniqueKeysWithValues: module.ports.map { ($0.id, $0) }
        )
        var boundPortsByNetID: [String: [RTLPort]] = [:]
        for binding in module.portBindings {
            guard let port = portsByID[binding.portID] else {
                throw GateLevelATPGError.scanImplementationMismatch(
                    "top-level port bindings reference an unknown port"
                )
            }
            boundPortsByNetID[binding.netID, default: []].append(port)
        }
        guard boundPortsByNetID[implementation.scanEnableNetID]?.contains(
            where: {
                $0.name == implementation.scanEnableSignal
                    && $0.direction == .input
            }
        ) == true,
              boundPortsByNetID[implementation.testModeNetID]?.contains(
                where: {
                    $0.name == implementation.testModeSignal
                        && $0.direction == .input
                }
              ) == true else {
            throw GateLevelATPGError.scanImplementationMismatch(
                "scan-enable or test-mode evidence is detached from its top-level input"
            )
        }
        var cellsByID: [String: GateCell] = [:]
        for cell in module.cells {
            guard cellsByID.updateValue(cell, forKey: cell.id) == nil else {
                throw GateLevelATPGError.scanImplementationMismatch(
                    "the transformed design contains duplicate cell identity \(cell.id)"
                )
            }
        }
        var retainedCellIDs = Set<String>()
        var retainedOutputNetIDs = Set<String>()
        var retainedChainIDs = Set<String>()
        var retainedScanInSignals = Set<String>()
        var retainedScanOutSignals = Set<String>()
        var chainCountsByDomain: [String: Int] = [:]
        for chain in implementation.chains {
            guard retainedChainIDs.insert(chain.chainID).inserted,
                  retainedScanInSignals.insert(chain.scanInSignal).inserted,
                  retainedScanOutSignals.insert(chain.scanOutSignal).inserted,
                  architecture.domains.contains(where: {
                      $0.id == chain.domainID
                  }),
                  boundPortsByNetID[chain.scanInNetID]?.contains(where: {
                      $0.name == chain.scanInSignal && $0.direction == .input
                  }) == true,
                  boundPortsByNetID[chain.scanOutNetID]?.contains(where: {
                      $0.name == chain.scanOutSignal && $0.direction == .output
                  }) == true,
                  !chain.elements.isEmpty,
                  chain.elements.indices.allSatisfy({
                      chain.elements[$0].position == $0
                  }),
                  chain.elements.first?.scanInNetID == chain.scanInNetID,
                  chain.elements.last?.outputNetID == chain.scanOutNetID else {
                throw GateLevelATPGError.scanImplementationMismatch(
                    "chain \(chain.chainID) has invalid order or endpoints"
                )
            }
            chainCountsByDomain[chain.domainID, default: 0] += 1
            for (index, element) in chain.elements.enumerated() {
                guard let cell = cellsByID[element.cellID],
                      cell.instanceName == element.instanceName,
                      cell.type == element.cellType,
                      netIDs.contains(element.dataNetID),
                      netIDs.contains(element.outputNetID),
                      netIDs.contains(element.clockNetID),
                      netIDs.contains(element.scanInNetID),
                      netIDs.contains(element.scanEnableNetID),
                      cell.pins.contains(where: {
                          $0.name == element.outputPinName
                            && $0.netID == element.outputNetID
                      }),
                      cell.pins.contains(where: {
                          $0.name == element.dataPinName
                            && $0.netID == element.dataNetID
                      }),
                      cell.pins.contains(where: {
                          $0.name == element.clockPinName
                            && $0.netID == element.clockNetID
                      }),
                      cell.pins.contains(where: {
                          $0.name == element.scanInPinName
                            && $0.netID == element.scanInNetID
                      }),
                      cell.pins.contains(where: {
                          $0.name == element.scanEnablePinName
                            && $0.netID == element.scanEnableNetID
                      }),
                      retainedCellIDs.insert(element.cellID).inserted,
                      retainedOutputNetIDs.insert(element.outputNetID).inserted,
                      element.scanEnableNetID
                        == implementation.scanEnableNetID else {
                    throw GateLevelATPGError.scanImplementationMismatch(
                        "element \(element.cellID) is detached from the transformed design"
                    )
                }
                switch (element.testModePinName, element.testModeNetID) {
                case let (.some(pinName), .some(netID)):
                    guard netID == implementation.testModeNetID,
                          netIDs.contains(netID),
                          cell.pins.contains(where: {
                              $0.name == pinName && $0.netID == netID
                          }) else {
                        throw GateLevelATPGError.scanImplementationMismatch(
                            "element \(element.cellID) has detached test-mode connectivity"
                        )
                    }
                case (nil, nil):
                    break
                default:
                    throw GateLevelATPGError.scanImplementationMismatch(
                        "element \(element.cellID) has incomplete test-mode connectivity"
                    )
                }
                if index > 0,
                   chain.elements[index - 1].outputNetID
                    != element.scanInNetID {
                    throw GateLevelATPGError.scanImplementationMismatch(
                        "chain \(chain.chainID) has a broken serial edge"
                    )
                }
                if let contract = configuration.sequentialCellContracts.first(
                    where: { $0.matches(cellType: element.cellType) }
                ), contract.elementKind != .edgeTriggered
                    || contract.clockEdge != .rising {
                    throw GateLevelATPGError.scanExecutionUnsupported(
                        "latches and non-rising-edge scan cells require a separate timing profile"
                    )
                }
            }
        }
        guard architecture.domains.allSatisfy({
            chainCountsByDomain[$0.id] == $0.chainCount
        }), retainedCellIDs.count == architecture.domains.reduce(0, {
            $0 + $1.estimatedElementCount
        }) else {
            throw GateLevelATPGError.scanImplementationMismatch(
                "realized chain or element coverage differs from the declared domains"
            )
        }
        let sequentialCellIDs = Set(module.cells.filter { cell in
            let name = cell.type.uppercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
            return name.hasPrefix("DFF") || name.hasPrefix("SDFF") || name.hasPrefix("SCAN") || name.hasPrefix("LATCH")
                || configuration.sequentialCellContracts.contains { $0.matches(cellType: cell.type) }
        }.map(\.id))
        guard sequentialCellIDs == retainedCellIDs else {
            throw GateLevelATPGError.scanImplementationMismatch("realized scan does not cover every sequential state element")
        }
        let clockPort = try realizedClockPortName(implementation: implementation, module: module)
        let controls = Set([clock.signalName, clockPort, architecture.scanEnableSignal, architecture.testModeSignal]
            + architecture.resets.map(\.signalName) + implementation.chains.map(\.scanInSignal))
        let functionalInputCount = module.ports.filter { $0.direction == .input && !controls.contains($0.name) }.count
        let bitCount = retainedCellIDs.count.addingReportingOverflow(functionalInputCount)
        guard !bitCount.overflow else {
            throw GateLevelATPGError.scanExecutionUnsupported("retained serial input count overflowed")
        }
        let inputLimit = configuration.maximumExhaustiveInputCount ?? 16
        guard bitCount.partialValue <= inputLimit, bitCount.partialValue < Int.bitWidth - 1 else {
            throw GateLevelATPGError.inputWidthExceedsLimit(count: bitCount.partialValue, limit: inputLimit)
        }
    }

}
