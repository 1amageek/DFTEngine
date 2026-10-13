import DFTCore
import CircuiteFoundation
import CircuiteFoundationCrypto
import Foundation
import SignoffToolSupport

public struct ProcessDFTExternalToolRunner: DFTExternalToolOutputProviding {
    public let descriptor: DFTExternalToolDescriptor
    public let executableURL: URL
    public let arguments: [String]
    public let workingDirectory: URL?
    public let environment: [String: String]?
    public let requestArgumentPlaceholder: String
    public let timeoutSeconds: Double
    public let terminationGraceSeconds: Double
    public let maximumOutputByteCount: UInt64
    public let cleanupTimeoutSeconds: Double

    public init(
        descriptor: DFTExternalToolDescriptor,
        executableURL: URL,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        environment: [String: String]? = nil,
        requestArgumentPlaceholder: String = "{request}",
        timeoutSeconds: Double = 300,
        terminationGraceSeconds: Double = 2,
        maximumOutputByteCount: UInt64,
        cleanupTimeoutSeconds: Double
    ) {
        self.descriptor = descriptor
        self.executableURL = executableURL
            .standardizedFileURL
            .resolvingSymlinksInPath()
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.requestArgumentPlaceholder = requestArgumentPlaceholder
        self.timeoutSeconds = timeoutSeconds
        self.terminationGraceSeconds = terminationGraceSeconds
        self.maximumOutputByteCount = maximumOutputByteCount
        self.cleanupTimeoutSeconds = cleanupTimeoutSeconds
    }

    public func run(requestData: Data) async throws -> Data {
        try await runWithOutput(requestData: requestData).standardOutput
    }

    public func runWithOutput(requestData: Data) async throws -> DFTExternalToolOutput {
        let digestBefore = try executableDigest()
        guard digestBefore.caseInsensitiveCompare(descriptor.binaryDigest) == .orderedSame else {
            throw DFTExternalToolError.executableIdentityMismatch(
                expected: descriptor.binaryDigest,
                actual: digestBefore
            )
        }
        let requestURL = FileManager.default.temporaryDirectory
            .appending(path: "dft-external-request-\(UUID().uuidString).json")
        do {
            try requestData.write(to: requestURL, options: .atomic)
        } catch {
            throw DFTExternalToolError.requestFileWriteFailed(error.localizedDescription)
        }

        do {
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments.map { argument in
                argument == requestArgumentPlaceholder ? requestURL.path : argument
            }
            if !arguments.contains(requestArgumentPlaceholder) {
                process.arguments?.append(requestURL.path)
            }
            process.currentDirectoryURL = workingDirectory
            process.environment = environment
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            let result = try await TimedProcessRunner(
                timeoutSeconds: timeoutSeconds,
                terminationGraceSeconds: terminationGraceSeconds,
                maximumOutputByteCount: maximumOutputByteCount,
                cleanupTimeoutSeconds: cleanupTimeoutSeconds
            ).run(process: process)
            let digestAfter = try executableDigest()
            guard digestAfter == digestBefore else {
                throw DFTExternalToolError.executableIdentityMismatch(
                    expected: digestBefore,
                    actual: digestAfter
                )
            }
            guard result.exitCode == 0 else {
                throw DFTExternalToolError.processExited(executablePath: executableURL.path,
                    output: DFTExternalToolOutput(standardOutput: result.standardOutputData,
                        standardError: result.standardErrorData, exitCode: result.exitCode))
            }
            let data = result.standardOutputData
            do {
                try FileManager.default.removeItem(at: requestURL)
            } catch {
                throw DFTExternalToolError.requestFileCleanupFailed(error.localizedDescription)
            }
            return DFTExternalToolOutput(
                standardOutput: data,
                standardError: result.standardErrorData,
                exitCode: result.exitCode
            )
        } catch {
            if case TimedProcessError.executionFailed(let failure) = error, failure.cleanupHandle != nil {
                throw error
            }
            do {
                try FileManager.default.removeItem(at: requestURL)
            } catch {
                throw DFTExternalToolError.requestFileCleanupFailed(error.localizedDescription)
            }
            throw error
        }
    }

    private func executableDigest() throws -> String {
        let data = try Data(contentsOf: executableURL, options: .mappedIfSafe)
        return try SHA256ContentDigester()
            .digest(data: data)
            .hexadecimalValue
    }
}
