import Foundation
import FretCore

final class PracticeTests {
    func testCapo() {
        let fixtures: [(shape: String, fret: Int, sounding: String)] = [
            ("C", 2, "D"), ("G", 2, "A"), ("Am", 2, "Bm"), ("D", 3, "F"),
            ("E", 1, "F"), ("Em", 4, "Abm"), ("Cadd9", 2, "Dadd9"),
            ("Asus2", 1, "Bbsus2"), ("Cmaj7", 3, "Ebmaj7"), ("C", 12, "C"),
            ("Gmaj7", 7, "Dmaj7"), ("Gmaj7", 12, "Gmaj7"),
        ]
        let detector = ChordDetector()
        for (name, fret, sounding) in fixtures {
            let shape = ChordLibrary.chord(name)!
            let samples = Synthesizer.chord(shape, capoFret: fret)
            let result = detector.analyze(samples: Array(samples.prefix(LiveAudioWindows.sampleCount)),
                                          sampleRate: LiveAudioWindows.sampleRate)
            expectEqual(result.chord, sounding, "\(name) shape at capo \(fret): \(result.candidates)")
            expectEqual(shape.transposed(by: fret).id, sounding)
            expectEqual(ChordLibrary.chord(sounding)?.transposed(by: -fret), shape)
        }
        let tab = ChordLibrary.chord("D")!.transposed(by: -2).tab
        expectEqual(tab, "e|--0---\nB|--1---\nG|--0---\nD|--2---\nA|--3---\nE|--x---")

        let suggested = Harmony.recommend(after: "D", key: MusicalKey.allCases.first { $0.root == 2 && !$0.minor },
                                          history: ["D"], easyOnly: true, capoFret: 2)
        expectEqual(suggested.count, 3)
        for recommendation in suggested {
            expect(recommendation.chord.transposed(by: -2).isEasy)
        }
    }

    func testMetronome() {
        for tempo in [40, 97, 240] {
            let pattern = MetronomePattern(bpm: tempo)
            let samples = pattern.samples()
            let rate = Double(MetronomePattern.sampleRate)
            let framesPerBeat = 60 * rate / Double(tempo)
            expectEqual(samples.count, Int((framesPerBeat * 4).rounded()))
            var peaks = [Float]()
            for beat in 0..<4 {
                let start = Int((Double(beat) * framesPerBeat).rounded())
                let click = samples[start..<(start + 480)]
                peaks.append(click.map(abs).max() ?? 0)
                expectEqual(samples[start + 500], 0)
                let time = (Double(beat) + 0.5) * pattern.beatDuration
                expectEqual(pattern.beat(at: time), beat)
                expectEqual(pattern.beat(at: time + 12 * pattern.barDuration), beat)
            }
            expect(peaks[0] > peaks[1] && peaks[1] > 0.1, "First beat should be accented")
        }
    }
}
