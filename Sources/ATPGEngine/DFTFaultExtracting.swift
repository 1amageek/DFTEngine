import DFTCore
import LogicIR
import LogicDesignSerialization

public protocol DFTFaultExtracting: Sendable {
    func extract(
        from snapshot: LogicDesignSnapshot,
        reference: LogicDesignReference
    ) throws -> DFTFaultUniverse
}
