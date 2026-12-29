import Foundation

public enum DFTOperation: String, Sendable, Hashable, Codable, CaseIterable {
    case scanInsertion
    case atpg
    case bist
}
