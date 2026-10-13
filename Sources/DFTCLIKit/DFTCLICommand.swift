import ATPGEngine
import BISTEngine
import CircuiteFoundation
import DFTCore
import DFTEngine
import DFTExternalTools
import DFTPatternExchange
import Foundation
import ScanInsertion

public struct DFTCLICommand: Sendable {
    private let outputWriter: any DFTCLIOutputWriting

    public init(
        outputWriter: any DFTCLIOutputWriting = StandardDFTCLIOutputWriter()
    ) {
        self.outputWriter = outputWriter
    }

    public func run(arguments: [String]) async throws -> Int {
        guard let command = arguments.first else {
            outputWriter.writeOutput(Self.usage)
            return 0
        }
        switch command {
        case "--help", "-h", "help":
            outputWriter.writeOutput(Self.usage)
            return 0
        case "capabilities":
            guard arguments.dropFirst().isEmpty else {
                throw DFTCLIError.unexpectedArguments(Array(arguments.dropFirst()))
            }
            let data = try DFTArtifactJSONEncoder().encode(capabilityReports())
            outputWriter.writeOutput(String(decoding: data, as: UTF8.self))
            return 0
        case "execute":
            return try await execute(arguments: Array(arguments.dropFirst()))
        case "import-openroad-scan":
            return try await importOpenROADScan(
                arguments: Array(arguments.dropFirst())
            )
        case "convert-scan-pattern":
            return try convertScanPattern(
                arguments: Array(arguments.dropFirst())
            )
        case "compose-atpg-request":
            return try await composeATPGRequest(
                arguments: Array(arguments.dropFirst())
            )
        case "replay":
            return try await replay(arguments: Array(arguments.dropFirst()))
        default:
            throw DFTCLIError.unknownCommand(command)
        }
    }

    private func composeATPGRequest(arguments: [String]) async throws -> Int {
        try validateOptions(
            arguments,
            allowed: [
                "--import-result",
                "--configuration",
                "--output-dir",
                "--result",
            ]
        )
        let importResult: OpenROADDFTScanImportResult = try decodeRequest(
            at: requiredOption("--import-result", in: arguments)
        )
        let configuration: DFTRealizedScanATPGRequestConfiguration =
            try decodeRequest(
                at: requiredOption("--configuration", in: arguments)
            )
        let outputDirectory = try requiredOption(
            "--output-dir",
            in: arguments
        )
        let store = try FileSystemDFTArtifactStore(
            rootURL: URL(fileURLWithPath: outputDirectory)
        )
        let request = try await DefaultDFTRealizedScanATPGRequestBuilder(
            artifactReader: store
        ).build(
            importResult: importResult,
            configuration: configuration
        )
        try writeResult(
            try DFTArtifactJSONEncoder().encode(request),
            to: option("--result", in: arguments)
        )
        return 0
    }

    private func convertScanPattern(arguments: [String]) throws -> Int {
        try validateOptions(
            arguments,
            allowed: ["--plan", "--name", "--format", "--result"]
        )
        let plan: DFTScanPatternExecutionPlan = try decodeRequest(
            at: requiredOption("--plan", in: arguments)
        )
        let name = try requiredOption("--name", in: arguments)
        let format = try requiredOption("--format", in: arguments)
        guard format == "stil" else {
            throw DFTCLIError.unsupportedPatternFormat(format)
        }
        let program = try DFTScanPatternExchangeConverter().program(
            from: plan,
            name: name
        )
        let data = try STILPatternCodec().encode(program)
        try writeResult(
            data,
            to: option("--result", in: arguments)
        )
        return 0
    }

    private func importOpenROADScan(arguments: [String]) async throws -> Int {
        try validateOptions(
            arguments,
            allowed: ["--request", "--output-dir", "--result"]
        )
        let requestPath = try requiredOption("--request", in: arguments)
        let outputDirectory = try requiredOption("--output-dir", in: arguments)
        let request: OpenROADDFTScanImportRequest = try decodeRequest(
            at: requestPath
        )
        let store = try FileSystemDFTArtifactStore(
            rootURL: URL(fileURLWithPath: outputDirectory)
        )
        let result = try await OpenROADDFTScanImporter(
            artifactReader: store,
            artifactStore: store
        ).importScan(request)
        try writeResult(
            try DFTArtifactJSONEncoder().encode(result),
            to: option("--result", in: arguments)
        )
        return 0
    }

    private func execute(arguments: [String]) async throws -> Int {
        try validateOptions(
            arguments,
            allowed: ["--request", "--output-dir", "--result"]
        )
        let requestPath = try requiredOption("--request", in: arguments)
        let outputDirectory = try requiredOption("--output-dir", in: arguments)
        let request: DFTRequest = try decodeRequest(at: requestPath)
        let projectRoot = URL(fileURLWithPath: outputDirectory)
        let store = try FileSystemDFTArtifactStore(rootURL: projectRoot)
        for artifact in request.executionInputArtifacts {
            let binding = try request.requireBinding(for: artifact)
            do {
                _ = try await DFTArtifactDataLoader.load(
                    reference: artifact,
                    binding: binding,
                    reader: store
                )
            } catch {
                throw DFTCLIError.inputIdentityMismatch(binding.logicalID)
            }
        }
        let result = try await DefaultDFTEngine(
            artifactStore: store,
            designLoader: FileSystemDFTDesignLoader(artifactReader: store),
            cellLibraryLoader: FileSystemDFTCellLibraryLoader(artifactReader: store),
            timingLibraryLoader: FileSystemDFTTimingLibraryLoader(artifactReader: store),
            constraintLoader: FileSystemDFTConstraintLoader(artifactReader: store),
            logicBISTCellMappingLoader: FileSystemDFTLogicBISTCellMappingLoader(
                artifactReader: store
            ),
            memoryBISTCellMappingLoader: FileSystemDFTMemoryBISTCellMappingLoader(artifactReader: store)
        ).execute(request)
        if result.status == .completed {
            try await DFTResultSemanticVerifier(atpgVerifier: GateLevelATPGResultSemanticVerifier())
                .validate(result, for: request, reading: store)
        }
        try await store.shutdown()
        try writeResult(
            try DFTArtifactJSONEncoder().encode(result),
            to: option("--result", in: arguments)
        )
        switch result.status {
        case .completed:
            return 0
        case .blocked:
            return 2
        case .cancelled:
            return 3
        case .failed:
            return 1
        }
    }

    private func replay(arguments: [String]) async throws -> Int {
        try validateOptions(
            arguments,
            allowed: [
                "--request",
                "--output-dir",
                "--compiler",
                "--compiler-descriptor",
                "--simulator",
                "--simulator-descriptor",
                "--timeout-seconds",
                "--termination-grace-seconds",
                "--maximum-output-bytes",
                "--cleanup-timeout-seconds",
                "--result",
            ]
        )
        let requestPath = try requiredOption("--request", in: arguments)
        let outputDirectory = try requiredOption("--output-dir", in: arguments)
        let compilerPath = try requiredOption("--compiler", in: arguments)
        let simulatorPath = try requiredOption("--simulator", in: arguments)
        let compilerDescriptor: DFTExternalToolDescriptor = try decodeDescriptor(
            at: requiredOption("--compiler-descriptor", in: arguments),
            role: "compiler"
        )
        let simulatorDescriptor: DFTExternalToolDescriptor = try decodeDescriptor(
            at: requiredOption("--simulator-descriptor", in: arguments),
            role: "simulator"
        )
        let request: DFTScanPatternReplayRequest = try decodeRequest(
            at: requestPath
        )
        let outputBudgetText = try requiredOption("--maximum-output-bytes", in: arguments)
        guard let outputBudget = UInt64(outputBudgetText), outputBudget > 0 else {
            throw DFTCLIError.invalidNumericOption(name: "--maximum-output-bytes", value: outputBudgetText)
        }
        let cleanupText = try requiredOption("--cleanup-timeout-seconds", in: arguments)
        guard let cleanupBudget = Double(cleanupText), cleanupBudget.isFinite, cleanupBudget > 0 else {
            throw DFTCLIError.invalidNumericOption(name: "--cleanup-timeout-seconds", value: cleanupText)
        }
        let projectRoot = URL(fileURLWithPath: outputDirectory)
        let store = try FileSystemDFTArtifactStore(rootURL: projectRoot)
        let result = try await IcarusDFTScanPatternReplayProvider(
            compilerDescriptor: compilerDescriptor,
            compilerURL: URL(fileURLWithPath: compilerPath),
            simulatorDescriptor: simulatorDescriptor,
            simulatorURL: URL(fileURLWithPath: simulatorPath),
            artifactReader: store,
            artifactStore: store,
            timeoutSeconds: try numericOption(
                "--timeout-seconds",
                in: arguments,
                default: 300
            ),
            terminationGraceSeconds: try numericOption(
                "--termination-grace-seconds",
                in: arguments,
                default: 2
            ),
            maximumOutputByteCount: outputBudget,
            cleanupTimeoutSeconds: cleanupBudget
        ).replay(request)
        try writeResult(
            try DFTArtifactJSONEncoder().encode(result),
            to: option("--result", in: arguments)
        )
        return 0
    }

    private func capabilityReports() -> [DFTCapabilityReport] {
        let store = InMemoryDFTArtifactStore()
        return [
            DeterministicScanInsertionEngine(artifactStore: store).capabilityReport,
            DeterministicATPGEngine(artifactStore: store).capabilityReport,
            DeterministicBISTEngine(artifactStore: store).capabilityReport,
            DefaultDFTEngine(artifactStore: store).capabilityReport,
        ]
    }

    private func decodeRequest<Value: Decodable>(at path: String) throws -> Value {
        let data = try readInput(at: path)
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw DFTCLIError.requestDecodeFailed(error.localizedDescription)
        }
    }

    private func decodeDescriptor(
        at path: String,
        role: String
    ) throws -> DFTExternalToolDescriptor {
        let data = try readInput(at: path)
        do {
            return try JSONDecoder().decode(
                DFTExternalToolDescriptor.self,
                from: data
            )
        } catch {
            throw DFTCLIError.descriptorDecodeFailed(
                role: role,
                message: error.localizedDescription
            )
        }
    }

    private func readInput(at path: String) throws -> Data {
        do {
            return try Data(
                contentsOf: URL(fileURLWithPath: path),
                options: .mappedIfSafe
            )
        } catch {
            throw DFTCLIError.inputReadFailed(path, error.localizedDescription)
        }
    }

    private func writeResult(_ data: Data, to path: String?) throws {
        guard let path else {
            outputWriter.writeOutput(String(decoding: data, as: UTF8.self))
            return
        }
        do {
            let resultURL = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(
                at: resultURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: resultURL, options: .atomic)
        } catch {
            throw DFTCLIError.resultWriteFailed(path, error.localizedDescription)
        }
    }

    private func requiredOption(
        _ name: String,
        in arguments: [String]
    ) throws -> String {
        guard let value = option(name, in: arguments), !value.isEmpty else {
            throw DFTCLIError.optionMissing(name)
        }
        return value
    }

    private func option(_ name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name),
              index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    private func numericOption(
        _ name: String,
        in arguments: [String],
        default defaultValue: Double
    ) throws -> Double {
        guard let value = option(name, in: arguments) else {
            return defaultValue
        }
        guard let result = Double(value), result.isFinite else {
            throw DFTCLIError.invalidNumericOption(name: name, value: value)
        }
        return result
    }

    private func validateOptions(
        _ arguments: [String],
        allowed: Set<String>
    ) throws {
        var seen = Set<String>()
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            guard allowed.contains(argument) else {
                throw DFTCLIError.unknownOption(argument)
            }
            guard seen.insert(argument).inserted else {
                throw DFTCLIError.duplicateOption(argument)
            }
            guard index + 1 < arguments.count,
                  !arguments[index + 1].hasPrefix("--") else {
                throw DFTCLIError.optionValueMissing(argument)
            }
            index += 2
        }
    }

    private static let usage = """
    dft-engine — deterministic DFT contract runner

    Commands:
      dft-engine capabilities
      dft-engine execute --request <request.json> --output-dir <project-root> [--result <result.json>]
      dft-engine import-openroad-scan --request <request.json>
        --output-dir <project-root> [--result <result.json>]
      dft-engine convert-scan-pattern --plan <execution-plan.json>
        --name <pattern-set-name> --format stil [--result <patterns.stil>]
      dft-engine compose-atpg-request --import-result <scan-import.json>
        --configuration <atpg-configuration.json> --output-dir <project-root>
        [--result <request.json>]
      dft-engine replay --request <request.json> --output-dir <project-root>
        --compiler <iverilog> --compiler-descriptor <descriptor.json>
        --simulator <vvp> --simulator-descriptor <descriptor.json>
        [--timeout-seconds <seconds>] [--termination-grace-seconds <seconds>]
        [--result <result.json>]

    Replay requires --maximum-output-bytes and --cleanup-timeout-seconds.
    Execute emits a DFT result and uses exit code 2 for blocked execution.
    Pattern conversion validates the neutral execution plan before serialization.
    Replay verifies retained input and executable identities before execution.
    """
}
