import ATPGEngine
import DFTCore
import LogicIR
import LogicDesignSerialization
import Synchronization

final class RecordingScanSequentialSimulator: GateLevelSequentialSimulating {
    private struct State {
        var serialExecutionCount = 0
        var installedState = false
    }
    private let state = Mutex(State())
    var serialExecutionCount: Int { state.withLock { $0.serialExecutionCount } }
    var installedState: Bool { state.withLock { $0.installedState } }

    func simulate(snapshot: LogicDesignSnapshot, inputCycles: [[String: Bool]],
                  initialState: [String: Bool], fault: DFTFault?) throws -> GateLevelSequentialSimulationResult {
        try simulate(snapshot: snapshot, inputCycles: inputCycles, initialState: initialState,
            fault: fault, sequentialContracts: [])
    }

    func simulate(snapshot: LogicDesignSnapshot, inputCycles: [[String: Bool]],
                  initialState: [String: Bool], fault: DFTFault?,
                  sequentialContracts: [DFTSequentialCellContract]) throws -> GateLevelSequentialSimulationResult {
        state.withLock {
            if inputCycles.count >= 6 { $0.serialExecutionCount += 1 }
            $0.installedState = $0.installedState || !initialState.isEmpty
        }
        return try GateLevelSequentialSimulator().simulate(snapshot: snapshot, inputCycles: inputCycles,
            initialState: initialState, fault: fault, sequentialContracts: sequentialContracts)
    }
}
