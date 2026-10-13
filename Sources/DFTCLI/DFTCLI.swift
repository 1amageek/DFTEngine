import DFTCLIKit
import Darwin
import Foundation
import SignoffToolSupport
import DFTCore
import DFTExternalTools

@main
enum DFTCLI {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            let exitCode = try await DFTCLICommand().run(
                arguments: arguments
            )
            Darwin.exit(Int32(exitCode))
        } catch let error as TimedProcessError {
            if case .executionFailed(let failure) = error {
                if let handle = failure.cleanupHandle {
                    let optionIndex = arguments.firstIndex(of: "--cleanup-timeout-seconds")
                    guard let optionIndex, optionIndex + 1 < arguments.count,
                          let budget = Double(arguments[optionIndex + 1]), budget.isFinite, budget > 0 else {
                        fatalError("Launched replay must retain its validated cleanup budget")
                    }
                    // Retain the live owner until joined cleanup succeeds. OS cleanup
                    // pending cannot promise bounded terminal CLI termination.
                    while true {
                        do { try await handle.close(timeoutSeconds: budget); break }
                        catch {
                            StandardDFTCLIOutputWriter().writeError(
                                "cleanup-pending pid=\(handle.processID) group=\(handle.processGroupID): \(error)"
                            )
                        }
                    }
                }
                do {
                    let data = try JSONEncoder().encode([
                        "status": "failed",
                        "cause": String(describing: failure.cause),
                        "standardOutputBase64": failure.standardOutputData.base64EncodedString(),
                        "standardErrorBase64": failure.standardErrorData.base64EncodedString(),
                    ])
                    StandardDFTCLIOutputWriter().writeError(String(decoding: data, as: UTF8.self))
                } catch {
                    StandardDFTCLIOutputWriter().writeError("Could not encode retained process failure: \(error)")
                }
            } else {
                StandardDFTCLIOutputWriter().writeError(error.localizedDescription)
            }
            Darwin.exit(1)
        } catch let error as DFTScanPatternReplayError {
            if case .processExited(_, let output) = error { emitProcessExit(output) }
            else { StandardDFTCLIOutputWriter().writeError(error.localizedDescription) }
            Darwin.exit(1)
        } catch let error as DFTExternalToolError {
            if case .processExited(_, let output) = error { emitProcessExit(output) }
            else { StandardDFTCLIOutputWriter().writeError(error.localizedDescription) }
            Darwin.exit(1)
        } catch {
            StandardDFTCLIOutputWriter().writeError(error.localizedDescription)
            Darwin.exit(1)
        }
    }

    private static func emitProcessExit(_ output: DFTExternalToolOutput) {
        do {
            let data = try JSONEncoder().encode([
                "status": "failed",
                "cause": "process-exit-\(output.exitCode)",
                "standardOutputBase64": output.standardOutput.base64EncodedString(),
                "standardErrorBase64": output.standardError.base64EncodedString(),
            ])
            StandardDFTCLIOutputWriter().writeError(String(decoding: data, as: UTF8.self))
        } catch {
            StandardDFTCLIOutputWriter().writeError("Could not encode retained process output: \(error)")
        }
    }
}
