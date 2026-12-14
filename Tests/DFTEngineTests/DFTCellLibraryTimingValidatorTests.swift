import DFTCore
import Foundation
import Testing
import TimingCore

@Suite("DFT cell-library timing contract")
struct DFTCellLibraryTimingValidatorTests {
    @Test("validator accepts a legal sequential scan replacement")
    func acceptsLegalReplacement() throws {
        let manifest = DFTCellLibraryManifest(
            processID: "fixture-process",
            version: "1",
            pdkDigest: String(repeating: "a", count: 64),
            bindings: [binding()],
            evidenceProvenance: DFTEvidenceProvenance(status: .corpusObserved)
        )
        let library = TimingLibrary(
            name: "fixture-liberty",
            cells: ["SDFF": try timingCell()]
        )

        let result = try DFTCellLibraryTimingValidator().validate(
            manifest: manifest,
            timingLibrary: library
        )

        #expect(result.validatedBindingIDs == ["dff-to-sdff"])
        #expect(result.timingCellNames == ["SDFF"])
        #expect(result.legalReplacementGroups == ["scan-flops"])
        #expect(result.clockToQBindingCount == 1)
    }

    @Test("validator blocks a scan mapping without clock-to-Q timing")
    func blocksMissingClockToQ() throws {
        let manifest = DFTCellLibraryManifest(
            processID: "fixture-process",
            version: "1",
            pdkDigest: String(repeating: "a", count: 64),
            bindings: [binding()],
            evidenceProvenance: DFTEvidenceProvenance(status: .corpusObserved)
        )
        var cell = try timingCell()
        cell.sequentialModel?.clockToQ = nil
        let library = TimingLibrary(name: "fixture-liberty", cells: ["SDFF": cell])

        do {
            _ = try DFTCellLibraryTimingValidator().validate(
                manifest: manifest,
                timingLibrary: library
            )
            Issue.record("A scan replacement without clock-to-Q timing must be blocked")
        } catch let error as DFTCellLibraryTimingError {
            #expect(error == .clockToQArcMissing(bindingID: "dff-to-sdff", cellName: "SDFF"))
        }
    }

    @Test func rejectsAmbiguousLibertyDataRoleAndEmptyClockBinding() throws {
        let fixture = try #require(Bundle.module.url(forResource: "cell-timing", withExtension: "lib", subdirectory: "Fixtures"))
        let text = try String(contentsOf: fixture, encoding: .utf8)
        let compound = text.replacingOccurrences(of: #"next_state : "D";"#, with: #"next_state : "D | SI";"#)
        let parsed = try LibertyParser().parse(Data(compound.utf8))
        let model = try #require(parsed.cells["SDFF"]?.sequentialModel)
        #expect(model.dataPin == nil)
        let unresolved = DFTCellLibraryTimingError.sequentialPinsUnavailable(bindingID: "dff-to-sdff", cellName: "SDFF")
        try expectRejection(binding(), in: parsed, error: unresolved)
        let noOutputFunction = text.replacingOccurrences(of: #"function : "IQ";"#, with: "")
        let missingOutput = try LibertyParser().parse(Data(noOutputFunction.utf8))
        let incomplete = try #require(missingOutput.cells["SDFF"]?.sequentialModel)
        #expect(incomplete.outputPin == nil)
        try expectRejection(binding(), in: missingOutput, error: unresolved)
        var noClock = binding()
        noClock.clockPinNames = []
        let cell = try timingCell()
        let library = TimingLibrary(name: "fixture", cells: ["SDFF": cell])
        try expectRejection(noClock, in: library, error: unresolved)
        var wrongData = binding()
        wrongData.dataPinName = "SI"
        try expectRejection(wrongData, in: library,
                            error: .sequentialPinMismatch(bindingID: "dff-to-sdff", expected: "SI", actual: "D"))
    }

    private func expectRejection(
        _ binding: DFTCellLibraryBinding, in library: TimingLibrary, error expected: DFTCellLibraryTimingError
    ) throws {
        let manifest = DFTCellLibraryManifest(
            processID: "fixture-process", version: "1", pdkDigest: String(repeating: "a", count: 64),
            bindings: [binding], evidenceProvenance: DFTEvidenceProvenance(status: .corpusObserved)
        )
        do {
            _ = try DFTCellLibraryTimingValidator().validate(manifest: manifest, timingLibrary: library)
            Issue.record("Invalid timing binding accepted")
        } catch let error as DFTCellLibraryTimingError {
            #expect(error == expected)
        }
    }

    private func binding() -> DFTCellLibraryBinding {
        DFTCellLibraryBinding(
            bindingID: "dff-to-sdff",
            functionalCellType: "DFF",
            scanCellType: "SDFF",
            dataPinName: "D",
            outputPinName: "Q",
            clockPinNames: ["CLK"],
            scanInPinName: "SI",
            scanEnablePinName: "SE",
            testModePinName: "TM",
            legalReplacementGroup: "scan-flops"
        )
    }

    private func timingCell() throws -> TimingCell {
        let constantTiming = try TimingLUT.constant(0.1)
        let arc = TimingArc(
            fromPin: "CLK",
            toPin: "Q",
            sense: .positiveUnate,
            delayRise: constantTiming,
            delayFall: constantTiming,
            transitionRise: constantTiming,
            transitionFall: constantTiming
        )
        return TimingCell(
            name: "SDFF",
            pins: [
                TimingPin(name: "D", direction: .input, isData: true),
                TimingPin(name: "CLK", direction: .input, isClock: true),
                TimingPin(name: "SI", direction: .input),
                TimingPin(name: "SE", direction: .input),
                TimingPin(name: "TM", direction: .input),
                TimingPin(name: "Q", direction: .output),
            ],
            arcs: [arc],
            sequentialModel: TimingSequentialModel(
                dataPin: "D",
                clockPin: "CLK",
                outputPin: "Q",
                clockToQ: arc
            )
        )
    }
}
