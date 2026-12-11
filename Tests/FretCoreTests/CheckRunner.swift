import Foundation

// A small framework-free runner so Command Line Tools are sufficient (no full Xcode/XCTest needed).
var failureCount = 0
func expect(_ condition: @autoclosure () -> Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    if !condition() { failureCount += 1; print("FAIL \(file):\(line) \(message)") }
}
func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    expect(actual == expected, "\(message) expected \(expected), got \(actual)", file: file, line: line)
}
func expectNotEqual<T: Equatable>(_ actual: T, _ unexpected: T, file: StaticString = #filePath, line: UInt = #line) {
    expect(actual != unexpected, "Unexpected \(actual)", file: file, line: line)
}
func expectNil<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) {
    expect(value == nil, "Expected nil, got \(String(describing: value))", file: file, line: line)
}
func expectFalse(_ value: Bool, file: StaticString = #filePath, line: UInt = #line) { expect(!value, file: file, line: line) }
func expectThrows<T>(_ expression: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line) {
    do { _ = try expression(); expect(false, "Expected an error", file: file, line: line) } catch {}
}

@main struct CheckRunner {
    static func main() {
        let detection = DetectionTests(), protocolChecks = ProtocolTests(), music = MusicTests(), tuner = TunerTests()
        let practice = PracticeTests()
        let tab = TabTranscriptionTests()
        let checks: [(String, () throws -> Void)] = [
            ("96 supported synthetic voicings", detection.testAllSupportedVoicings),
            ("original 10-chord regression", detection.testOriginalTenWithIndependentVoicings),
            ("sus2/sus4 bass disambiguation", detection.testSuspendedRootAmbiguity),
            ("quiet / detuned chords", detection.testQuietAndSlightlyDetunedChords),
            ("silence / noise / single note", detection.testSilenceNoiseAndSingleNoteAreNotChords),
            ("unsupported chord rejection", detection.testUnsupportedChordDoesNotBecomeSupportedChord),
            ("malformed audio", detection.testMalformedAudioDoesNotCrash),
            ("live microphone windows / rapid chord changes", detection.testLiveAnalysis),
            ("E vs. Eadd9 with strong B overtones", detection.testAddedNinthNeedsIndependentEvidence),
            ("basic chords vs. false sevenths under strong overtones", detection.testOvertonesDoNotCreateSevenths),
            ("tuner: six strings, sharp/flat offsets, and octave separation", tuner.testStandardStrings),
            ("tuner: microphone windows and unreliable inputs", tuner.testLiveInput),
            ("capo: sounding chords, relative tabs, and easy shapes", practice.testCapo),
            ("metronome: beat spacing and bar loop", practice.testMetronome),
            ("tablature: bass and guitar pitches, timing, and frets", tab.testBassAndGuitarRiffs),
            ("tablature: guitar chord shapes and silence", tab.testGuitarChordShapesAndSilence),
            ("tablature: BPM grid, editable JSON, and guitar/bass slides", tab.testRhythmAndSlides),
            ("TCP fragmentation / coalescing", protocolChecks.testFragmentationAndCoalescing),
            ("partial second frame", protocolChecks.testPartialSecondFrameWaitsForMoreData),
            ("TCP length bounds", protocolChecks.testLengthValidation),
            ("PCM and metadata endianness", protocolChecks.testPCMIsLittleEndianAndMetadataIsBigEndian),
            ("invalid PCM rejection", protocolChecks.testMalformedSamplesRejected),
            ("guitar fingering pitch classes", music.testFingeringsContainExactlyTheirChordTones),
            ("recommendation key / difficulty", music.testRecommendationsRespectKeyAndDifficulty),
            ("dominant resolution", music.testDominantCanResolveToTonic),
            ("96 chords / enharmonic aliases / filters", music.testCatalogueAliasesAndFilters),
            ("diagram ranges / finger assignments / barres", music.testDiagramRangesAndFingers),
            ("seventh harmony / suspended resolution", music.testExtendedHarmonyAndSusResolution),
            ("free mode / three distinct roles / difficulty", music.testFreeRecommendations),
            ("history sensitivity / ambiguous key / movement", music.testHistoryAndTonalAmbiguity)
        ]
        for (name, run) in checks {
            let before = failureCount
            do { try run() } catch { failureCount += 1; print("FAIL: \(error)") }
            if before == failureCount { print("PASS: \(name)") }
        }
        print("\(checks.count) check groups, \(failureCount) failures. Synthetic inputs only.")
        if failureCount > 0 { exit(1) }
    }
}
