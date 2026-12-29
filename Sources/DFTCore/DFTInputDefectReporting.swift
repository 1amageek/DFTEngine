/// An error that can identify the request input whose contract was violated.
///
/// Conforming errors name a correction only for a defect of the supplied input
/// or for the control that set a refused limit. Search, transformation and
/// tool failures return `nil`; their description carries the observed facts.
public protocol DFTInputDefectReporting: Error {
    /// The single correction for the defective input, or `nil` when no input is defective.
    var inputCorrection: String? { get }
}
