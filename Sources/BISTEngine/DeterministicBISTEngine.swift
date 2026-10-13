import Foundation
import DFTCore
import LogicIR
import LogicDesignSerialization

public struct DeterministicBISTEngine: BISTExecuting {
    public let artifactStore: any DFTArtifactStoring
    public let designLoader: (any DFTDesignLoading)?
    public let constraintLoader: any DFTConstraintLoading
    public let logicBISTCellMappingLoader: any DFTLogicBISTCellMappingLoading
    public let memoryBISTCellMappingLoader: any DFTMemoryBISTCellMappingLoading
    public let implementationID: String

    public init(
        artifactStore: any DFTArtifactStoring = InMemoryDFTArtifactStore(),
        designLoader: (any DFTDesignLoading)? = nil,
        constraintLoader: any DFTConstraintLoading = UnavailableDFTConstraintLoader(),
        logicBISTCellMappingLoader: any DFTLogicBISTCellMappingLoading =
            UnavailableDFTLogicBISTCellMappingLoader(),
        memoryBISTCellMappingLoader: any DFTMemoryBISTCellMappingLoading =
            UnavailableDFTMemoryBISTCellMappingLoader(),
        implementationID: String = "native-deterministic-bist"
    ) {
        self.artifactStore = artifactStore
        self.designLoader = designLoader
        self.constraintLoader = constraintLoader
        self.logicBISTCellMappingLoader = logicBISTCellMappingLoader
        self.memoryBISTCellMappingLoader = memoryBISTCellMappingLoader
        self.implementationID = implementationID
    }

    public func execute(
        _ request: DFTRequest
    ) async throws -> DFTResult {
        let startedAt = Date()
        let engineID = "dft.bist"
        do {
            try Task.checkCancellation()
            let issues = request.validationIssues(for: .bist)
            guard issues.isEmpty else {
                return try DFTExecutionSupport.result(
                    request: request,
                    engineID: engineID,
                    implementationID: implementationID,
                    status: .blocked,
                    diagnostics: DFTExecutionSupport.diagnostics(for: issues),
                    payload: DFTPayload(
                        transformedDesign: nil,
                        faultCoverage: nil,
                        evidenceProvenance: evidenceProvenance,
                        assumptions: ["BIST insertion was not attempted because request prerequisites are incomplete"]
                    ),
                    startedAt: startedAt
                )
            }
            guard let configuration = request.bistConfiguration else {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_BIST_PREREQUISITE_MISSING",
                    message: "BIST configuration is required."
                )
            }
            do {
                let constraintBindings = try request.constraints.artifacts.map {
                    try request.requireBinding(for: $0)
                }
                try DFTConstraintValidator().validate(
                    try await constraintLoader.load(
                        request.constraints,
                        bindings: constraintBindings
                    ),
                    request: request
                )
            } catch {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_CONSTRAINT_VALIDATION_FAILED",
                    message: error.localizedDescription,
                    entity: "constraints",
                    actions: ["provide_constraint_loader", "repair_test_mode_constraints"]
                )
            }
            let testModeSignal = configuration.testModeSignal
                ?? request.testIntent?.testModeSignal
                ?? request.scanArchitecture?.testModeSignal
            guard let testModeSignal, !testModeSignal.isEmpty else {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_BIST_TEST_MODE_MISSING",
                    message: "BIST insertion requires an explicit test-mode signal.",
                    entity: "bistConfiguration.testModeSignal",
                    actions: ["declare_bist_test_mode_signal"]
                )
            }
            guard !configuration.name.isEmpty,
                  !configuration.controllerCellName.isEmpty,
                  !configuration.signatureRegisterName.isEmpty,
                  !configuration.targetInstances.isEmpty,
                  configuration.patternCount > 0 else {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_BIST_CONFIGURATION_INVALID",
                    message: "BIST name, controller, signature register, targets and pattern count are required.",
                    entity: "bistConfiguration",
                    actions: ["provide_complete_bist_configuration"]
                )
            }
            if configuration.kind == .memory {
                guard configuration.memoryBindings?.isEmpty == false,
                      configuration.memoryBindings?.allSatisfy(\.isStructurallyComplete) == true else {
                    return try blocked(
                        request: request,
                        engineID: engineID,
                        startedAt: startedAt,
                        code: "DFT_BIST_MEMORY_BINDINGS_MISSING",
                        message: "Memory BIST requires complete macro port bindings.",
                        entity: "bistConfiguration.memoryBindings",
                        actions: ["declare_memory_macro_bindings"]
                    )
                }
                guard let mapping = configuration.memoryCellMapping else {
                    return try blocked(
                        request: request,
                        engineID: engineID,
                        startedAt: startedAt,
                        code: "DFT_BIST_MEMORY_CELL_MAPPING_MISSING",
                        message: "Canonical memory BIST requires a process-bound helper-cell and macro mapping artifact.",
                        entity: "bistConfiguration.memoryCellMapping",
                        actions: ["attach_memory_bist_cell_mapping"]
                    )
                }
                do {
                    let loadedMapping = try await memoryBISTCellMappingLoader.load(
                        mapping,
                        binding: request.requireBinding(for: mapping.artifact)
                    )
                    guard loadedMapping == mapping.manifest else {
                        throw DFTMemoryBISTCellMappingError.contentMismatch
                    }
                    guard mapping.processID == request.pdk.processID,
                          mapping.pdkDigest == request.pdk.digest else {
                        throw DFTMemoryBISTCellMappingError.contentMismatch
                    }
                } catch {
                    return try blocked(
                        request: request,
                        engineID: engineID,
                        startedAt: startedAt,
                        code: "DFT_BIST_MEMORY_CELL_MAPPING_LOAD_FAILED",
                        message: error.localizedDescription,
                        entity: mapping.artifact.id.description,
                        actions: ["verify_memory_bist_mapping_artifact", "align_mapping_with_request_pdk"]
                    )
                }
            } else {
                guard configuration.targetBindings?.isEmpty == false else {
                    return try blocked(
                        request: request,
                        engineID: engineID,
                        startedAt: startedAt,
                        code: "DFT_BIST_TARGET_BINDINGS_MISSING",
                        message: "Canonical logic BIST requires target input/output pin bindings.",
                        entity: "bistConfiguration.targetBindings",
                        actions: ["declare_bist_target_pin_bindings"]
                    )
                }
                guard let declaredMapping = configuration.logicCellMapping else {
                    return try blocked(
                        request: request,
                        engineID: engineID,
                        startedAt: startedAt,
                        code: "DFT_BIST_CELL_MAPPING_MISSING",
                        message: "Canonical logic BIST requires a process-bound helper-cell mapping artifact.",
                        entity: "bistConfiguration.logicCellMapping",
                        actions: ["attach_logic_bist_cell_mapping"]
                    )
                }
                do {
                    let loadedMapping = try await logicBISTCellMappingLoader.load(
                        declaredMapping,
                        binding: request.requireBinding(
                            for: declaredMapping.artifact
                        )
                    )
                    guard loadedMapping == declaredMapping.manifest,
                          declaredMapping.processID == request.pdk.processID,
                          declaredMapping.pdkDigest == request.pdk.digest else {
                        throw DFTLogicBISTCellMappingError.contentMismatch
                    }
                } catch {
                    return try blocked(
                        request: request,
                        engineID: engineID,
                        startedAt: startedAt,
                        code: "DFT_BIST_CELL_MAPPING_LOAD_FAILED",
                        message: error.localizedDescription,
                        entity: declaredMapping.artifact.id.description,
                        actions: ["verify_bist_mapping_artifact", "align_inline_mapping_with_artifact"]
                    )
                }
            }
            guard let designLoader else {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_DESIGN_LOADER_MISSING",
                    message: "Canonical BIST requires a digest-verified LogicDesignSnapshot loader.",
                    entity: "design",
                    actions: ["inject_design_loader", "provide_gate_level_design_artifact"]
                )
            }
            let sourceSnapshot: LogicDesignSnapshot
            do {
                sourceSnapshot = try await designLoader.load(
                    request.design,
                    binding: request.requireBinding(for: request.design.artifact)
                )
            } catch {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_DESIGN_LOAD_FAILED",
                    message: "Could not load the canonical design for BIST: \(error.localizedDescription)",
                    entity: request.design.artifact.id.description,
                    actions: ["verify_design_artifact_integrity", "repair_gate_level_snapshot"]
                )
            }
            let seed = try configuration.randomSeed
                ?? DFTDeterministicHasher().seed(for: "\(request.design.designDigest):\(configuration.name)")
            let transform: DFTGateLevelBISTTransformResult
            do {
                if configuration.kind == .memory {
                    guard let mapping = configuration.memoryCellMapping else {
                        throw DFTMemoryBISTCellMappingError.loaderUnavailable
                    }
                    transform = try DFTGateLevelMemoryBISTTransformer().transform(
                        snapshot: sourceSnapshot,
                        configuration: configuration,
                        mapping: mapping,
                        testModeSignal: testModeSignal
                    )
                } else {
                    let clockSignal = configuration.clockSignal
                        ?? request.scanArchitecture?.clocks.first?.signalName
                    guard let clockSignal, !clockSignal.isEmpty else {
                        return try blocked(
                            request: request,
                            engineID: engineID,
                            startedAt: startedAt,
                            code: "DFT_BIST_CLOCK_MISSING",
                            message: "Canonical logic BIST requires an explicit clock signal.",
                            entity: "bistConfiguration.clockSignal",
                            actions: ["declare_bist_clock_signal"]
                        )
                    }
                    transform = try DFTGateLevelBISTTransformer().transform(
                        snapshot: sourceSnapshot,
                        configuration: configuration,
                        testModeSignal: testModeSignal,
                        clockSignal: clockSignal,
                        seed: seed
                    )
                }
            } catch {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_BIST_GATE_LEVEL_TRANSFORM_FAILED",
                    message: error.localizedDescription,
                    entity: request.design.topDesignName,
                    actions: ["repair_bist_target_bindings", "repair_gate_connectivity", "qualify_bist_helper_cells"]
                )
            }
            let structure = DFTBISTStructure(
                name: configuration.name,
                kind: configuration.kind,
                controllerCellName: configuration.controllerCellName,
                targetInstances: configuration.targetInstances.sorted(),
                patternCount: configuration.patternCount,
                signatureRegisterName: configuration.signatureRegisterName,
                seed: seed,
                testModeSignal: testModeSignal,
                logicCellMapping: configuration.logicCellMapping,
                memoryBindings: configuration.memoryBindings,
                memoryCellMapping: configuration.memoryCellMapping
            )
            let transformedArtifact = DFTTransformedDesignArtifact(
                runID: request.runID,
                operation: .bist,
                sourceDesign: request.design,
                bistStructure: structure,
                assumptions: [
                    "the canonical LogicDesignSnapshot was loaded and digest-verified",
                    "target input pins are isolated through explicit test-mode mux structures",
                    "target output pins are captured and compacted into a signature path",
                    "controller, mux and compactor helper cells require process evidenceProvenance before physical signoff"
                ]
            )
            let transformedData = try LogicDesignSnapshotCodec.encode(transform.snapshot)
            let transformedContent = DFTArtifactContent(
                artifactID: "dft-bist-transformed-design",
                fileName: "bist-transformed-design.json",
                kind: .netlist,
                format: .json,
                data: transformedData
            )
            let structureData = try DFTArtifactJSONEncoder().encode(structure)
            let structureContent = DFTArtifactContent(
                artifactID: "dft-bist-structure",
                fileName: "bist-structure.json",
                kind: .netlist,
                format: .json,
                data: structureData
            )
            let transformedReference = try DFTArtifactBatch.reference(
                for: transformedContent
            )
            let transformedDesign = LogicDesignReference(
                artifact: transformedReference,
                topDesignName: request.design.topDesignName,
                designDigest: transform.snapshot.designDigest ?? "",
                provenance: LogicDesignProvenance(
                    sourceDesignDigest: request.design.provenance?.sourceDesignDigest ?? request.design.designDigest,
                    inputDesignDigest: request.design.designDigest,
                    transformationID: "dft-bist-insertion",
                    producerID: "DFTEngine",
                    producerVersion: implementationID,
                    runID: request.runID
                )
            )
            guard let baseReference = request.inputs.first(where: {
                $0 == request.design.artifact
            }) else {
                return try blocked(
                    request: request,
                    engineID: engineID,
                    startedAt: startedAt,
                    code: "DFT_DESIGN_INPUT_MISSING",
                    message: "The source design artifact is missing from the request input set.",
                    entity: request.design.topDesignName,
                    actions: ["include_source_design_artifact"]
                )
            }
            let diff = DFTDesignDiff(
                runID: request.runID,
                title: "Insert \(configuration.kind.rawValue) BIST \(configuration.name)",
                actor: "DFTEngine/\(implementationID)",
                baseSnapshot: baseReference,
                proposedSnapshot: transformedReference,
                changes: transform.generatedCellIDs.map { cellID in
                    DFTDesignDiffChange(
                        changeID: "add-\(cellID)",
                        domain: .circuit,
                        operation: .add,
                        path: "gate.modules[\(request.design.topDesignName)].cells[\(cellID)]",
                        after: .string("canonical BIST helper cell"),
                        summary: "Add BIST helper cell \(cellID)."
                    )
                } + transform.transformedTargetInstances.map { instanceName in
                    DFTDesignDiffChange(
                        changeID: "transform-\(instanceName)",
                        domain: .circuit,
                        operation: .modify,
                        path: "gate.modules[\(request.design.topDesignName)].cells[\(instanceName)]",
                        after: .string("test-mode isolated BIST target binding"),
                        summary: "Add test-mode BIST isolation around target \(instanceName)."
                    )
                },
                createdAt: startedAt
            )
            let diffData = try DFTArtifactJSONEncoder().encode(diff)
            let diffContent = DFTArtifactContent(
                artifactID: "dft-bist-design-diff",
                fileName: "bist-design-diff.json",
                kind: .designDiff,
                format: .json,
                data: diffData
            )
            let artifacts = try await artifactStore.storeBatch(
                [transformedContent, structureContent, diffContent],
                runID: request.runID
            )

            return try DFTExecutionSupport.result(
                request: request,
                engineID: engineID,
                implementationID: implementationID,
                status: .completed,
                diagnostics: [
                    DFTDiagnostic(
                        severity: .info,
                        code: "DFT_BIST_INSERTION_COMPLETED",
                        message: "Transformed canonical gate design for \(configuration.kind.rawValue) BIST \(configuration.name).",
                        entity: configuration.name
                    )
                ],
                artifactBindings: artifacts,
                payload: DFTPayload(
                    transformedDesign: transformedDesign,
                    faultCoverage: nil,
                    designDiff: diff,
                    bistStructure: structure,
                    evidenceProvenance: evidenceProvenance,
                    assumptions: transformedArtifact.assumptions
                ),
                startedAt: startedAt,
                seed: seed
            )
        } catch is CancellationError {
            return try DFTExecutionSupport.result(
                request: request,
                engineID: engineID,
                implementationID: implementationID,
                status: .cancelled,
                diagnostics: [
                    DFTDiagnostic(
                        severity: .warning,
                        code: "DFT_EXECUTION_CANCELLED",
                        message: "BIST insertion was cancelled before completion."
                    )
                ],
                payload: DFTPayload(
                    transformedDesign: nil,
                    faultCoverage: nil,
                    evidenceProvenance: evidenceProvenance
                ),
                startedAt: startedAt
            )
        }
    }

    public var capabilityReport: DFTCapabilityReport {
        DFTCapabilityReport(
            engineID: "dft.bist",
            implementationID: implementationID,
            implementationVersion: DFTExecutionSupport.implementationVersion,
            capabilities: [
                "logic_bist_structure": .available,
                "canonical_gate_bist_transformation": .available,
                "memory_bist_structure": .available,
                "immutable_design_artifact": .available,
                "design_diff": .available,
                "memory_macro_legality": .available
            ],
            limitations: [
                "The native logic and memory paths transform bounded canonical gate contracts; helper cells require process evidenceProvenance.",
                "Memory BIST requires an immutable process-bound helper-cell mapping and rejects unsupported macro or algorithm identities.",
                "The generated structure does not claim functional equivalence until a downstream gate approves it."
            ],
            evidenceProvenance: evidenceProvenance
        )
    }

    private var evidenceProvenance: DFTEvidenceProvenance {
        DFTEvidenceProvenance(
            status: .smokeObserved,
            notes: ["deterministic structure generation; no macro oracle correlation"]
        )
    }

    private func blocked(
        request: DFTRequest,
        engineID: String,
        startedAt: Date,
        code: String,
        message: String,
        entity: String? = nil,
        actions: [String] = []
    ) throws -> DFTResult {
        try DFTExecutionSupport.result(
            request: request,
            engineID: engineID,
            implementationID: implementationID,
            status: .blocked,
            diagnostics: [
                DFTDiagnostic(
                    severity: .error,
                    code: code,
                    message: message,
                    entity: entity,
                    suggestedActions: actions
                )
            ],
            payload: DFTPayload(
                transformedDesign: nil,
                faultCoverage: nil,
                evidenceProvenance: evidenceProvenance
            ),
            startedAt: startedAt
        )
    }
}
