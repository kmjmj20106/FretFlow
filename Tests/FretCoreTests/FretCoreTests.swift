import Foundation
import FretCore

final class DetectionTests {
    let detector = ChordDetector()

    func testAllSupportedVoicings() {
        for chord in ChordLibrary.all {
            let result = detector.analyze(samples: Synthesizer.chord(chord), sampleRate: 22_050)
            expectEqual(result.chord, chord.id, "\(chord.id): \(result.candidates), margin \(result.margin)")
        }
    }

    func testQuietAndSlightlyDetunedChords() {
        for id in ["C", "D", "G", "Am", "Em", "F#m", "Bb", "Cmaj7", "Am7", "D7", "Dsus4", "Cadd9"] {
            for detune in [-12.0, 12.0] {
                let samples = Synthesizer.chord(ChordLibrary.chord(id)!, detuneCents: detune).map { $0 * 0.22 }
                expectEqual(detector.analyze(samples: samples, sampleRate: 22_050).chord, id, "\(id) at \(detune) cents")
            }
        }
    }

    func testSilenceNoiseAndSingleNoteAreNotChords() {
        expectEqual(detector.analyze(samples: Array(repeating: 0, count: 16_384), sampleRate: 22_050).status, "silence")
        expectNil(detector.analyze(samples: Synthesizer.tones(midi: [45]), sampleRate: 22_050).chord)
        var seed: UInt64 = 42
        let noise: [Float] = (0..<16_384).map { _ in
            seed = seed &* 6364136223846793005 &+ 1
            return Float(Double(seed >> 32) / Double(UInt32.max) - 0.5) * 0.2
        }
        expectNil(detector.analyze(samples: noise, sampleRate: 22_050).chord)
    }

    func testUnsupportedChordDoesNotBecomeSupportedChord() {
        let result = detector.analyze(samples: Synthesizer.tones(midi: [48, 51, 54, 60, 63]), sampleRate: 22_050)
        expectNil(result.chord)
        expectEqual(result.status, "unsupported")
        expectEqual(result.candidates.first?.chord, "Cdim")
    }

    func testOriginalTenWithIndependentVoicings() {
        let voicings: [String: [Int]] = [
            "C": [48,52,55,60,64], "D": [50,57,62,66], "E": [40,47,52,56,59,64],
            "F": [41,48,53,57,60,65], "G": [43,47,50,55,59,67], "A": [45,52,57,61,64],
            "Am": [45,52,57,60,64], "Dm": [50,57,62,65], "Em": [40,47,52,55,59,64], "Bm": [47,54,59,62,66]
        ]
        for (name, midi) in voicings {
            expectEqual(detector.analyze(samples: Synthesizer.tones(midi: midi), sampleRate: 22_050).chord, name)
        }
    }

    func testSuspendedRootAmbiguity() {
        // The same pitch classes can name different sus chords. These fixtures differ in bass.
        for (name, midi) in [("Csus2", [48,50,55,60,67]), ("Gsus4", [43,48,50,55,60,67]),
                             ("Gsus2", [43,45,50,55,62,67]), ("Dsus4", [50,57,62,67])] {
            expectEqual(detector.analyze(samples: Synthesizer.tones(midi: midi), sampleRate: 22_050).chord, name)
        }
    }

    func testMalformedAudioDoesNotCrash() {
        expectNil(detector.analyze(samples: [], sampleRate: 22_050).chord)
        expectNil(detector.analyze(samples: [Float.nan], sampleRate: 22_050).chord)
        expectNil(detector.analyze(samples: [0.2], sampleRate: 0).chord)
        expectEqual(detector.analyze(samples: Array(repeating: 0.1, count: 100), sampleRate: 22_050).status, "short")
    }

    func testAddedNinthNeedsIndependentEvidence() {
        let rate = LiveAudioWindows.sampleRate

        func pluckedChord(_ midiNotes: [Int], ninthGain: Double, frames: Int, attenuateLowB: Bool) -> [Float] {
            var samples = [Float](repeating: 0, count: frames)
            for (string, midi) in midiNotes.enumerated() {
                let frequency = 440 * pow(2, Double(midi - 69) / 12)
                let pitch = midi % 12
                let thirdHarmonic = pitch == 11 ? 0.70 : 0.18
                let partials = attenuateLowB && midi == 47
                    ? [0.25, 0.60, 0.56, 0.25, 0.08, 0.40, 0.05, 0.045, 0.04]
                    : [1.0, 0.31, thirdHarmonic, 0.10, 0.08, thirdHarmonic * 0.50, 0.05, 0.045, 0.04]
                let gain = pitch == 6 ? ninthGain : 1
                for index in samples.indices {
                    let time = Double(index) / Double(rate) - Double(string) * 0.006
                    guard time >= 0 else { continue }
                    let phase = 2 * Double.pi * frequency * time
                    let tone = partials.enumerated().reduce(0.0) { sum, partial in
                        sum + partial.element * sin(phase * Double(partial.offset + 1))
                    }
                    samples[index] += Float(tone * gain * 0.06 * min(1, time / 0.005) * exp(-2 * time))
                }
            }
            return samples
        }

        let fixtures: [(id: String, notes: [Int], ninthGain: Double)] = [
            ("E", [40, 47, 52, 56, 59, 64], 1),
            ("Eadd9", [40, 47, 54, 56, 59, 64], 0.6),
            ("Eadd9", [40, 47, 52, 56, 59, 66], 1),
        ]
        for frames in [LiveAudioWindows.sampleCount, 16_384] {
            for attenuateLowB in [false, true] {
                for fixture in fixtures {
                    let samples = pluckedChord(fixture.notes, ninthGain: fixture.ninthGain, frames: frames,
                                               attenuateLowB: attenuateLowB)
                    let result = detector.analyze(samples: samples, sampleRate: rate)
                    expectEqual(result.chord, fixture.id, "\(frames) samples, notes \(fixture.notes), attenuated low B: \(attenuateLowB): \(result.candidates)")
                }
            }
        }
    }

    func testLiveAnalysis() {
        let rate = LiveAudioWindows.sampleRate
        for chord in ChordLibrary.all {
            var windows = LiveAudioWindows(inputRate: Double(rate))
            let samples = Synthesizer.chord(chord)
            let window = windows.append(Array(samples.prefix(LiveAudioWindows.sampleCount)))
            expectEqual(window.flatMap { detector.analyze(samples: $0, sampleRate: rate).chord }, chord.id)
        }

        // When multiple windows fit in one callback, only the newest due window is sent.
        var burst = LiveAudioWindows(inputRate: Double(rate))
        let ramp = (0..<14_336).map { Float($0) }
        expectEqual(burst.append(ramp), Array(ramp.suffix(LiveAudioWindows.sampleCount)))

        for inputRate in [44_100, 48_000] {
            let chords = ["C", "G", "Am", "Em", "Cmaj7", "Dm7", "G7", "C", "Dsus4", "D"]
            let samplesPerChord = Int(Double(inputRate) * 0.60)
            let samples = chords.flatMap {
                Synthesizer.chord(ChordLibrary.chord($0)!, sampleRate: inputRate, duration: 0.60)
            }
            var windows = LiveAudioWindows(inputRate: Double(inputRate))
            var previous: String?
            var confirmed = [(chord: String, frame: Int)]()
            let callbackSizes = [512, 1024, 575, 2048]
            var cursor = 0
            var callback = 0
            while cursor < samples.count {
                let end = min(samples.count, cursor + callbackSizes[callback % callbackSizes.count])
                let window = windows.append(Array(samples[cursor..<end]))
                cursor = end
                callback += 1
                guard let window else { continue }
                let chord = detector.analyze(samples: window, sampleRate: rate).chord
                if let chord, chord == previous, chord != confirmed.last?.chord {
                    confirmed.append((chord, cursor))
                }
                previous = chord
            }
            expectEqual(confirmed.map(\.chord), chords, "Live chord changes at \(inputRate) Hz")
            for (index, result) in confirmed.enumerated() {
                let delay = Double(result.frame - index * samplesPerChord) / Double(inputRate)
                expect((0...0.50).contains(delay), "\(result.chord) delay \(delay)s at \(inputRate) Hz")
            }
        }
    }

    func testOvertonesDoNotCreateSevenths() {
        let rate = LiveAudioWindows.sampleRate
        let count = LiveAudioWindows.sampleCount
        let cBrightness: [Int: (gain: Double, harmonic: Double)] = [
            52: (0.65, 1.15), 64: (0.85, 0.80), 55: (0.65, 0.50)
        ]
        let dBrightness: [Int: (gain: Double, harmonic: Double)] = [65: (0.85, 1.30)]
        let fixtures = [("C", 0, "C", cBrightness), ("Cmaj7", 0, "Cmaj7", cBrightness),
                        ("Dm", 0, "Dm", dBrightness), ("Dm7", 0, "Dm7", dBrightness),
                        ("C", 3, "Eb", cBrightness)]
        for (shape, capo, expected, brightness) in fixtures {
            var samples = [Float](repeating: 0, count: count)
            let notes = ChordLibrary.chord(shape)!.midiNotes
            for (string, note) in notes.enumerated() {
                let frequency = 440 * pow(2, Double(note + capo - 69) / 12)
                let (gain, third) = brightness[note] ?? (1, 0.17)
                let partials = [1.0, 0.25, third, 0.10, 0.08, third * 0.5]
                for frame in samples.indices {
                    let time = Double(frame) / Double(rate) - Double(string) * 0.006
                    guard time >= 0 else { continue }
                    let phase = 2 * Double.pi * frequency * time
                    let value = partials.enumerated().reduce(0.0) { sum, partial in
                        sum + partial.element * sin(phase * Double(partial.offset + 1))
                    }
                    samples[frame] += Float(gain * 0.06 * value * min(1, time / 0.004) * exp(-2 * time))
                }
            }
            let result = detector.analyze(samples: samples, sampleRate: rate)
            expectEqual(result.chord, expected, "\(shape) at capo \(capo): \(result.candidates)")
        }
    }
}

final class ProtocolTests {
    func testFragmentationAndCoalescing() throws {
        let first = Data("first payload".utf8), second = Data("second".utf8)
        let stream = Wire.frame(first) + Wire.frame(second)
        var decoder = FrameDecoder(), received = [Data]()
        for byte in stream { received.append(contentsOf: try decoder.append(Data([byte]))) }
        expectEqual(received, [first, second])
        var coalesced = FrameDecoder()
        expectEqual(try coalesced.append(stream), [first, second])
    }

    func testPartialSecondFrameWaitsForMoreData() throws {
        let first = Wire.frame(Data([1,2,3])), second = Wire.frame(Data([4,5,6]))
        var decoder = FrameDecoder()
        expectEqual(try decoder.append(first + second.prefix(5)), [Data([1,2,3])])
        expectEqual(try decoder.append(Data(second.dropFirst(5))), [Data([4,5,6])])
    }

    func testLengthValidation() {
        let invalidHeaders: [[UInt8]] = [[0,0,0,0], [127,255,255,255], [0,16,0,1]]
        for bytes in invalidHeaders {
            var decoder = FrameDecoder()
            expectThrows(try decoder.append(Data(bytes)))
        }
    }

    func testPCMIsLittleEndianAndMetadataIsBigEndian() throws {
        let samples = [Float](repeating: 0.5, count: 4096)
        let encoded = Wire.audio(sequence: 0x01020304, sampleRate: 22_050, samples: samples)
        expectEqual(Array(encoded[5..<9]), [1,2,3,4])
        expectEqual(Array(encoded[13..<17]), [0,0,0,63])
        let decoded = try Wire.decodeAudio(Data(encoded.dropFirst(4)))
        expectEqual(decoded.sequence, 0x01020304)
        expectEqual(decoded.sampleRate, 22_050)
        expectEqual(decoded.samples, samples)
    }

    func testMalformedSamplesRejected() {
        let invalidRate = Wire.audio(sequence: 1, sampleRate: 1, samples: Array(repeating: 0, count: 4096))
        expectThrows(try Wire.decodeAudio(Data(invalidRate.dropFirst(4))))
        let nan = Wire.audio(sequence: 1, sampleRate: 22_050, samples: Array(repeating: Float.nan, count: 4096))
        expectThrows(try Wire.decodeAudio(Data(nan.dropFirst(4))))
        expectThrows(try Wire.decodeAudio(Data([1,2,3])))
    }
}

final class MusicTests {
    func testFingeringsContainExactlyTheirChordTones() {
        for chord in ChordLibrary.all {
            expectEqual(chord.frets.count, 6)
            expectEqual(chord.fingers.count, 6)
            let actual = Set(chord.midiNotes.map { $0 % 12 })
            let expected = Set(chord.pitchClasses)
            expect(actual.isSubset(of: expected), "\(chord.id) has a non-chord tone")
            let required = chord.quality.isSeventh ? expected.subtracting([(chord.root + 7) % 12]) : expected
            expect(required.isSubset(of: actual), "\(chord.id) is missing a defining tone")
            expectEqual(chord.midiNotes.min().map { $0 % 12 }, chord.root, "\(chord.id) bass")
        }
    }

    func testRecommendationsRespectKeyAndDifficulty() {
        for key in MusicalKey.allCases {
            let allowed = Set(key.chords)
            for current in ChordLibrary.all {
                let results = Harmony.recommend(after: current.id, key: key, history: [current.id], easyOnly: true)
                expect(results.count <= 3)
                let eligible = ChordLibrary.all.filter { allowed.contains($0.id) && $0.id != current.id && $0.isEasy }
                expectEqual(results.count, min(3, Set(eligible.map { Set($0.pitchClasses) }).count))
                expectEqual(Set(results.map(\.id)).count, results.count)
                for result in results {
                    expect(allowed.contains(result.id))
                    expectNotEqual(result.id, current.id)
                    expectFalse(result.chord.barre)
                    expect(result.chord.isEasy)
                }
            }
        }
    }

    func testDominantCanResolveToTonic() {
        expectEqual(Harmony.recommend(after: "G", key: .c, history: ["Dm", "G"], easyOnly: false).first?.chord.triadID, "C")
        expectEqual(Harmony.recommend(after: "E", key: .am, history: ["Am", "Dm", "E"], easyOnly: false).first?.chord.triadID, "Am")
    }

    func testCatalogueAliasesAndFilters() {
        expectEqual(ChordLibrary.all.count, 96)
        expectEqual(Set(ChordLibrary.all.map(\.id)).count, 96)
        for quality in ChordQuality.allCases {
            expectEqual(ChordLibrary.search("", quality: quality).count, 12)
        }
        for (a, b) in [("C#", "Db"), ("F#m", "G♭m"), ("Bb7", "A#7"), ("Ebmaj7", "D♯maj7")] {
            expectEqual(ChordLibrary.chord(a), ChordLibrary.chord(b))
        }
        expect(ChordLibrary.search("Dbmaj7").contains { $0.id == "C#maj7" })
        expectEqual(ChordLibrary.search("  F#m  ", quality: .minor).map(\.id), ["F#m"])
        expectEqual(ChordLibrary.search("qwerty").count, 0)
    }

    func testDiagramRangesAndFingers() {
        for chord in ChordLibrary.all {
            for index in 0..<6 {
                let fret = chord.frets[index]
                if fret > 0 {
                    expect((1...4).contains(chord.fingers[index]), chord.id)
                    expect((chord.firstFret..<(chord.firstFret + chord.visibleFrets)).contains(fret), chord.id)
                } else { expectEqual(chord.fingers[index], 0, chord.id) }
            }
            for finger in 1...4 {
                let frets = (0..<6).filter { chord.fingers[$0] == finger }.map { chord.frets[$0] }
                expect(Set(frets).count <= 1, "\(chord.id): one finger spans different frets")
            }
            for barre in chord.barres {
                for index in barre.fromString...barre.toString {
                    expect(chord.frets[index] == -1 || chord.frets[index] >= barre.fret, "\(chord.id): barre blocks a lower/open note")
                }
            }
        }
        expectEqual(ChordLibrary.chord("Abm")!.firstFret, 4)
        expectEqual(ChordLibrary.chord("Fadd9")!.barres.first?.toString, 4)
    }

    func testExtendedHarmonyAndSusResolution() {
        expectEqual(Harmony.recommend(after: "Dm7", key: .c, history: ["Cmaj7", "Dm7"], easyOnly: false).first?.id, "G7")
        expectEqual(Harmony.recommend(after: "G7", key: .c, history: ["Dm7", "G7"], easyOnly: false).first?.chord.root, 0)
        expectEqual(Harmony.recommend(after: "Dsus4", key: .g, history: ["G", "Dsus4"], easyOnly: false).first?.id, "D")
        expectEqual(Harmony.recommend(after: "???", key: .c, history: [], easyOnly: false).count, 0)
    }
    func testFreeRecommendations() {
        for current in ChordLibrary.all {
            for easy in [false, true] {
                let suggestions = Harmony.recommend(after: current.id, history: [current.id], easyOnly: easy)
                expectEqual(suggestions.count, 3, current.id)
                expectEqual(Set(suggestions.map(\.id)).count, 3)
                expectEqual(suggestions.map(\.role), RecommendationRole.allCases)
                expectEqual(Set(suggestions.map { Set($0.chord.pitchClasses) }).count, 3)
                for suggestion in suggestions {
                    expectNotEqual(suggestion.id, current.id)
                    expect(!easy || suggestion.chord.isEasy)
                    expect(!suggestion.reason.isEmpty)
                }
            }
        }
        let free = Harmony.recommend(after: "C", history: ["C"], easyOnly: false)
        expect(free.contains { !MusicalKey.c.chords.contains($0.id) }, "Free mode must allow out-of-key colors")
        expect(free.contains { $0.chord.root == 0 }, "Same-root colors should remain available")
    }

    func testHistoryAndTonalAmbiguity() {
        let one = Harmony.inferKeys(history: ["C"])
        expectEqual(one.count, 24)
        expect(one[0].weight < 0.5, "A single chord must not lock a key")
        expect(abs(one.map(\.weight).reduce(0,+) - 1) < 0.0001)
        let cHistory = ["C", "F", "Dm", "G", "C"]
        let gHistory = ["G", "D", "Bm", "Am", "D", "G"]
        expectEqual(Harmony.inferKeys(history: cHistory).first?.key, .c)
        expectEqual(Harmony.inferKeys(history: gHistory).first?.key, .g)
        let a = Harmony.recommend(after: "C", history: ["C","F","Dm","G","C"], easyOnly: false).map(\.id)
        let b = Harmony.recommend(after: "C", history: ["G","D","Bm","Em","D","C"], easyOnly: false).map(\.id)
        expect(a != b, "Earlier history should change recommendations for the same current chord")
        expectEqual(Harmony.inferKeys(history: Array(repeating: "Eb", count: 9) + Array(repeating: "G", count: 8)).map(\.weight), Harmony.inferKeys(history: Array(repeating: "G", count: 8)).map(\.weight))
        expectEqual(Harmony.pitchMotion(from: ChordLibrary.chord("C")!, to: ChordLibrary.chord("C")!), 0)
        expectEqual(Harmony.handMotion(from: ChordLibrary.chord("C")!, to: ChordLibrary.chord("C")!), 0)
    }

}
