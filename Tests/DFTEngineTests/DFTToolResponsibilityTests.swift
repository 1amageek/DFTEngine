import ATPGEngine
import BISTEngine
import CircuiteFoundation
@testable import DFTCLIKit
import DFTCore
import DFTEngine
import Foundation
import LogicDesignSerialization
import LogicIR
import ScanInsertion
import Testing

/// Verifies the boundary described by "Tool and agent responsibility" in SPEC.md.
extension DFTEngineImplementationTests {
    /// Design, search and process advice that DFT results must not contain.
    private static let removedProposals = [
        "add_test_points", "add_scan_observation_points", "increase_", "reduce_", "review_",
        "inspect_", "retain_", "qualify_", "repair_", "use_a_", "use_declared_",
        "inject_a_qualified", "select_gate_level_fault_source", "run_scan_insertion_first",
        "run_logic_elaboration", "attach_qualification_evidence", "approv",
    ]

    /// Returns the diagnostic for `code` after checking the encoded result for proposals.
    private func diagnostic(_ code: String, in result: DFTResult) throws -> DFTDiagnostic {
        let json = String(decoding: try DFTArtifactJSONEncoder().encode(result), as: UTF8.self)
        #expect(json.contains(code))
        for proposal in Self.removedProposals {
            #expect(!json.contains(proposal), "Encoded result contains \(proposal)")
        }
        #expect(result.diagnostics.allSatisfy { $0.suggestedActions.count <= 1 })
        return try #require(result.dftDiagnostics.first { $0.code == code })
    }

    @Test("an untestable fault reports facts without a proposal")
    func untestableFaultReportsFactsOnly() async throws {
        let snapshot = makeCombinationalSnapshot()
        let result = try await DeterministicATPGEngine(
            designLoader: InMemoryDFTDesignLoader(snapshot: snapshot),
            constraintLoader: FixtureConstraintLoader(),
            simulator: NonDetectingGateLevelSimulator()
        ).execute(makeRequest(
            operation: .atpg,
            designDigest: try LogicDesignSnapshotCodec.digest(snapshot),
            scanArchitecture: scanArchitecture(),
            atpgConfiguration: DFTATPGConfiguration(patternLength: 2, faultSource: .gateLevel)
        ))

        #expect(result.status == .blocked)
        #expect(result.payload.coverageEvidence?.untestableFaultCount == 4)
        let fault = try diagnostic("DFT_GATE_LEVEL_FAULT_UNTESTABLE", in: result)
        #expect(fault.entity != nil)
        #expect(fault.suggestedActions.isEmpty)
        let summary = try diagnostic("DFT_ATPG_BLOCKED", in: result)
        #expect(summary.message.contains("4 untestable fault(s)"))
        #expect(summary.suggestedActions.isEmpty)
    }

    @Test("process model failures report facts without a proposal")
    func processModelFailureReportsFactsOnly() async throws {
        let rejected = try await DeterministicATPGEngine(
            constraintLoader: FixtureConstraintLoader(),
            processFaultModel: ProcessSpecificFaultModelFixture(),
            processFaultPatternVerifier: ProcessSpecificFaultPatternVerifierFixture(
                acceptedPattern: "00000000"
            )
        ).execute(makeProcessSpecificATPGRequest())
        let rejection = try diagnostic("DFT_PROCESS_FAULT_PATTERN_REJECTED", in: rejected)
        #expect(rejection.entity == "m1-leakage")
        #expect(rejection.suggestedActions.isEmpty)

        let missing = try await DeterministicATPGEngine(
            constraintLoader: FixtureConstraintLoader()
        ).execute(makeProcessSpecificATPGRequest())
        #expect(try diagnostic("DFT_PROCESS_FAULT_MODEL_MISSING", in: missing)
            .suggestedActions.isEmpty)
    }

    @Test("a failed scan transformation reports facts without a proposal")
    func scanTransformFailureReportsFactsOnly() async throws {
        var architecture = scanArchitecture()
        architecture.clocks[0].signalName = "unbound_clock"
        architecture.domains[0].estimatedElementCount = 2
        let result = try await executeScanInsertion(
            architecture: architecture,
            clockSignal: "unbound_clock"
        )

        #expect(result.status == .blocked)
        let failure = try diagnostic("DFT_GATE_LEVEL_TRANSFORM_FAILED", in: result)
        #expect(failure.message.contains("unbound_clock"))
        #expect(failure.suggestedActions.isEmpty)
    }

    @Test("a refused exhaustive limit names its control and the applied value")
    func refusedInputLimitNamesItsControl() async throws {
        let snapshot = makeCombinationalSnapshot()
        let result = try await DeterministicATPGEngine(
            designLoader: InMemoryDFTDesignLoader(snapshot: snapshot),
            constraintLoader: FixtureConstraintLoader()
        ).execute(makeRequest(
            operation: .atpg,
            designDigest: try LogicDesignSnapshotCodec.digest(snapshot),
            scanArchitecture: scanArchitecture(),
            atpgConfiguration: DFTATPGConfiguration(
                patternLength: 2,
                faultSource: .gateLevel,
                maximumExhaustiveInputCount: 1
            )
        ))

        #expect(result.status == .blocked)
        let refusal = try diagnostic("DFT_GATE_LEVEL_ATPG_BLOCKED", in: result)
        #expect(refusal.message.contains("2 primary inputs"))
        #expect(refusal.message.contains("limit is 1"))
        #expect(refusal.suggestedActions == ["atpgConfiguration.maximumExhaustiveInputCount"])
    }

    @Test("defective inputs name exactly one correction")
    func defectiveInputsNameOneCorrection() async throws {
        let unavailableConstraints = try await DeterministicATPGEngine().execute(
            makeProcessSpecificATPGRequest()
        )
        #expect(try diagnostic("DFT_CONSTRAINT_VALIDATION_FAILED", in: unavailableConstraints)
            .suggestedActions == ["provide_constraint_loader"])

        var architecture = scanArchitecture()
        architecture.domains[0].estimatedElementCount = 2
        let foreignLibrary = try await executeScanInsertion(
            architecture: architecture,
            pdkDigest: String(repeating: "f", count: 64)
        )
        let mismatch = try diagnostic("DFT_CELL_LIBRARY_LOAD_FAILED", in: foreignLibrary)
        #expect(mismatch.message.contains("pdkDigest"))
        #expect(mismatch.suggestedActions == ["correct_cell_library_reference"])

        let missingTimingLoader = try await executeScanInsertion(
            architecture: architecture,
            providesTimingLibraryLoader: false
        )
        #expect(try diagnostic("DFT_CELL_LIBRARY_LOAD_FAILED", in: missingTimingLoader)
            .suggestedActions == ["provide_timing_library_loader"])

        let wrongCount = try await executeScanInsertion(architecture: scanArchitecture())
        #expect(try diagnostic("DFT_GATE_LEVEL_TRANSFORM_FAILED", in: wrongCount)
            .suggestedActions == ["correct_estimated_scan_element_count"])

        let mapping = makeLogicBISTCellMapping()
        var differentManifest = mapping.manifest
        differentManifest.expectedSignature = "0000"
        let bist = try await DeterministicBISTEngine(
            constraintLoader: FixtureConstraintLoader(),
            logicBISTCellMappingLoader: FixedLogicBISTCellMappingLoader(manifest: differentManifest)
        ).execute(makeRequest(
            operation: .bist,
            testIntent: DFTTestIntent(
                name: "production-test",
                modes: ["bist"],
                testModeSignal: "test_mode",
                scanEnableSignal: "scan_en"
            ),
            bistConfiguration: DFTBISTConfiguration(
                name: "logic-bist",
                kind: .logic,
                controllerCellName: "LBIST_CTRL",
                targetInstances: ["u_ff0"],
                patternCount: 128,
                signatureRegisterName: "misr_q",
                clockSignal: "scan_clk",
                targetBindings: [DFTBISTTargetBinding(
                    instanceName: "u_ff0",
                    patternInputPinNames: ["D"],
                    responseOutputPinNames: ["Q"]
                )],
                logicCellMapping: mapping
            )
        ))
        let conflict = try diagnostic("DFT_BIST_CELL_MAPPING_LOAD_FAILED", in: bist)
        #expect(conflict.message.contains("does not match"))
        #expect(conflict.suggestedActions.isEmpty)
    }

    @Test("typed errors separate input defects from facts")
    func typedErrorsSeparateInputDefectsFromFacts() {
        let corrections: [(any Error, [String])] = [
            (DFTDesignLoaderError.designDigestMismatch(expected: "a", actual: "b"),
             ["supply_design_matching_reference"]),
            (DFTCellLibraryTimingError.bindingGroupMissing("b"), ["declare_legal_replacement_group"]),
            (DFTScanPlanningError.maximumChainLengthExceeded(domainID: "core", actual: 9, maximum: 4),
             ["scanArchitecture.domains.core.maximumChainLength"]),
            (DFTGateLevelBISTTransformError.targetInstanceMissing("u0"), ["correct_bist_target_instances"]),
            (DFTConstraintError.modeSetMismatch(expected: ["a"], actual: ["b"]), []),
            (DFTCellLibraryTimingError.sequentialPinMismatch(bindingID: "b", expected: "D", actual: "E"), []),
            (DFTGateLevelScanTransformError.scanCellMappingMismatch(
                functionalType: "DFF", expected: "SDFF", actual: "SDFFX"), []),
            (DFTGateLevelScanTransformError.domainElementCountMismatch(
                domainID: "core", expected: 1, actual: 2), []),
            (DFTGateLevelMemoryBISTTransformError.unsupportedAlgorithm("march"), []),
            (GateLevelATPGError.simulationFailed(faultID: "f", message: "m"), []),
            (CancellationError(), []),
        ]
        for (error, expected) in corrections {
            #expect(DFTInputCorrection.actions(for: error) == expected, "\(error)")
        }
    }

    @Test("request issues name at most one correction")
    func requestIssuesNameAtMostOneCorrection() throws {
        var architecture = scanArchitecture()
        architecture.domains[0].clockID = "undeclared"
        var portRemoval = DFTScanInsertionPolicy(scanCellName: "SDFF")
        portRemoval.preserveFunctionalPorts = false
        var unknownCells = DFTScanInsertionPolicy(scanCellName: "SDFF")
        unknownCells.allowUnknownCells = true
        let scanIssues = [portRemoval, unknownCells].flatMap { policy -> [DFTRequestValidationIssue] in
            makeRequest(
                operation: .scanInsertion,
                scanArchitecture: architecture,
                insertionPolicy: policy
            ).validationIssues(for: .scanInsertion)
        }
        let atpgIssues = makeRequest(
            operation: .atpg,
            atpgConfiguration: DFTATPGConfiguration(patternFormat: .stil)
        ).validationIssues(for: .atpg)
        let bistIssues = makeRequest(operation: .bist).validationIssues(for: .bist)

        for issue in scanIssues + atpgIssues + bistIssues {
            #expect(issue.suggestedActions.count <= 1, "\(issue.code)")
            for proposal in Self.removedProposals {
                #expect(!issue.suggestedActions.contains { $0.contains(proposal) })
            }
        }
        let corrections = Set((scanIssues + atpgIssues + bistIssues).flatMap(\.suggestedActions))
        #expect(corrections.isSuperset(of: [
            "attach_cell_library_binding_manifest", "preserve_functional_ports",
            "disable_unknown_cell_acceptance", "declare_referenced_scan_clock",
            "declare_scan_domains_and_chains", "declare_fault_universe",
            "select_json_pattern_format", "declare_bist_controller_and_targets",
        ]))
    }

    @Test("the command line refuses undeclared commands and options")
    func commandLineRefusesUndeclaredEntries() async throws {
        let command = DFTCLICommand(outputWriter: RecordingDFTCLIOutputWriter())
        for name in ["repair", "suggest", "plan", "approve"] {
            do {
                _ = try await command.run(arguments: [name])
                Issue.record("Command \(name) was accepted")
            } catch DFTCLIError.unknownCommand(let refused) {
                #expect(refused == name)
            }
        }
        do {
            _ = try await command.run(arguments: ["execute", "--suggest", "true"])
            Issue.record("An undeclared option was accepted")
        } catch DFTCLIError.unknownOption(let refused) {
            #expect(refused == "--suggest")
        }
    }

    @Test("catalogs list executable operations only")
    func catalogListsExecutableOperationsOnly() async throws {
        let writer = RecordingDFTCLIOutputWriter()
        #expect(try await DFTCLICommand(outputWriter: writer).run(arguments: ["capabilities"]) == 0)
        let output = try #require(writer.output.first)
        let reports = try JSONDecoder().decode([DFTCapabilityReport].self, from: Data(output.utf8))

        #expect(reports.map(\.engineID) == ["dft.scan-insertion", "dft.atpg", "dft.bist", "dft"])
        for proposal in Self.removedProposals {
            #expect(!output.contains(proposal), "Capability report contains \(proposal)")
        }
        let router = try #require(reports.last)
        #expect(Set(router.capabilities.keys)
            == ["scan_insertion", "atpg", "bist", "operation_routing"])
        #expect(DFTOperation.allCases.map(\.rawValue) == ["scanInsertion", "atpg", "bist"])
    }

    /// Executes scan insertion on a two-flop design with the supplied inputs.
    private func executeScanInsertion(
        architecture: DFTScanArchitecture,
        clockSignal: String = "scan_clk",
        pdkDigest: String? = nil,
        providesTimingLibraryLoader: Bool = true
    ) async throws -> DFTResult {
        let snapshot = makeGateSnapshot(sequentialCellCount: 2)
        var manifest = makeCellLibraryManifest()
        if let pdkDigest {
            manifest.pdkDigest = pdkDigest
        }
        let timingLibraryLoader = providesTimingLibraryLoader
            ? InMemoryDFTTimingLibraryLoader(library: try makeTimingLibrary(for: manifest))
            : nil
        return try await DeterministicScanInsertionEngine(
            designLoader: InMemoryDFTDesignLoader(snapshot: snapshot),
            cellLibraryLoader: InMemoryDFTCellLibraryLoader(manifest: manifest),
            timingLibraryLoader: timingLibraryLoader,
            constraintLoader: FixtureConstraintLoader(clockSignal: clockSignal)
        ).execute(makeRequest(
            operation: .scanInsertion,
            designDigest: try LogicDesignSnapshotCodec.digest(snapshot),
            cellLibrary: try makeCellLibraryReference(manifest: manifest),
            scanArchitecture: architecture,
            insertionPolicy: DFTScanInsertionPolicy(scanCellName: "SDFF")
        ))
    }
}
