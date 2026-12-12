import Foundation
import FretCore

final class TabTranscriptionTests {
    func testRhythmAndSlides() throws {
        let rate = 22_050
        let period = 0.5
        let pulse = pluckedNote(55, sampleRate: rate, duration: 0.12)
        let gap = [Float](repeating: 0, count: Int(period * Double(rate)) - pulse.count)
        let seconds = Array(repeating: pulse + gap, count: 14).flatMap { $0 }
        let beat = TabBeat.estimate(samples: seconds, sampleRate: rate)
        expect(beat.detected)
        expect(abs(beat.bpm - 120) < 3, "BPM \(beat.bpm)")
        let transcription = try TabTranscriber.transcribe(samples: seconds, sampleRate: rate, instrument: .guitar)
        var score = TabScore(transcription: transcription, referenceBeat: beat)
        expectEqual(score.notes.count, 14)
        expectEqual(zip(score.notes, score.notes.dropFirst()).map { $1.tick - $0.tick }, Array(repeating: 4, count: 13))
        let sourceTime = score.time(for: score.notes[5].tick)
        score.setTempo(100)
        expect(abs(score.time(for: score.notes[5].tick) - sourceTime) <= score.tickSeconds / 2)
        let reloaded = try JSONDecoder().decode(TabScore.self, from: JSONEncoder().encode(score))
        expectEqual(reloaded, score)
        expect(reloaded.isValid(for: .guitar, audioDuration: 7))

        var ending = score
        ending.bpm = 48 * 15 / ending.duration
        ending.offset = -0.005
        ending.notes = []
        expectEqual(ending.lastTick, 48)
        ending.notes = [TabScoreNote(tick: 47, length: 2, frets: [0, nil, nil, nil, nil, nil])]
        expectEqual(ending.lastTick, 49)

        var rapid = score
        for index in rapid.notes.indices {
            rapid.notes[index].tick = index
            rapid.notes[index].length = 2
        }
        let unedited = rapid
        expectFalse(rapid.setTempo(50))
        expectEqual(rapid, unedited)
        expect(rapid.setTempo(150))
        expect(zip(rapid.notes, rapid.notes.dropFirst()).allSatisfy { $0.tick + $0.length <= $1.tick })

        for (instrument, start) in [(TabInstrument.guitar, 55), (.bass, 40)] {
            var phase = 0.0
            let sweep = (0..<rate).map { index -> Float in
                let t = Double(index) / Double(rate)
                let midi = Double(start) + 3 * min(1, max(0, (t - 0.30) / 0.20))
                let hz = 440 * pow(2, (midi - 69) / 12)
                phase += 2 * .pi * hz / Double(rate)
                return Float((sin(phase) + 0.3 * sin(2 * phase)) * min(1, t * 80) * 0.2)
            }
            let played = try TabTranscriber.transcribe(samples: sweep, sampleRate: rate, instrument: instrument)
            expect(played.events.contains(where: \.slide), "Slide on \(instrument): \(played.events.map(\.midi))")
            let stepped = pluckedNote(start, sampleRate: rate, duration: 0.32)
                + pluckedNote(start + 3, sampleRate: rate, duration: 0.32)
            let attacked = try TabTranscriber.transcribe(samples: stepped, sampleRate: rate, instrument: instrument)
            expectFalse(attacked.events.contains(where: \.slide))
        }
    }

    func testBassAndGuitarRiffs() throws {
        let rate = 44_100
        let fixtures: [(TabInstrument, [Int], [Int])] = [
            (.bass, [28, 31, 33, 36, 40, 43], [28, 33, 38, 43]),
            (.guitar, [40, 47, 52, 64, 69, 76], [40, 45, 50, 55, 59, 64])
        ]
        for (instrument, melody, tuning) in fixtures {
            let noteLength = 0.22
            let silence = 0.075
            let gap = [Float](repeating: 0, count: Int(Double(rate) * silence))
            let signal = gap + melody.flatMap {
                pluckedNote($0, sampleRate: rate, duration: noteLength) + gap
            }
            let tab = try TabTranscriber.transcribe(samples: signal, sampleRate: rate, instrument: instrument)
            expectEqual(tab.events.compactMap(\.midi), melody, "\(instrument)")
            expectEqual(tab.events.count, melody.count)
            for (index, pair) in zip(tab.events, melody).enumerated() {
                let (event, note) = pair
                let expectedStart = silence + (noteLength + silence) * Double(index)
                expect(abs(event.start - expectedStart) < 0.065, "onset \(event.start) vs \(expectedStart)")
                expect(event.duration > 0.13 && event.duration < 0.29, "duration \(event.duration)")
                expectEqual(event.frets.count, tuning.count)
                let reconstructed = zip(tuning, event.frets).compactMap { open, fret in fret.map { open + $0 } }
                expectEqual(reconstructed, [note], "Playable standard-tuning position")
            }
            expect(tab.text.contains("Time(s) |"))
            expect(tab.text.contains("Hold(s) |"))
            expectEqual(tab.text.contains("e       |"), instrument == .guitar)
        }
        let repeated = pluckedNote(33, sampleRate: rate, duration: 0.36)
            + pluckedNote(33, sampleRate: rate, duration: 0.26)
        let repeatedTab = try TabTranscriber.transcribe(samples: repeated, sampleRate: rate, instrument: .bass)
        expectEqual(repeatedTab.events.compactMap(\.midi), [33, 33], "A reattack without a rest is a second event")
        if let restart = repeatedTab.events.last {
            expect(abs(restart.start - 0.36) < 0.05, "reattack \(restart.start)")
        }
    }

    func testGuitarChordShapesAndSilence() throws {
        let rate = 22_050
        let rest = [Float](repeating: 0, count: rate / 5)
        let expected = ["C", "G", "Am"]
        let signal = expected.flatMap { id in Synthesizer.chord(ChordLibrary.chord(id)!, duration: 0.65) + rest }
        let guitar = try TabTranscriber.transcribe(samples: signal, sampleRate: rate, instrument: .guitar)
        expectEqual(guitar.events.compactMap(\.chord), expected)
        for event in guitar.events where event.chord == "C" {
            expectEqual(event.frets, [nil, 3, 2, 0, 1, 0])
        }
        expect(guitar.text.contains("Chord   |"))
        let quiet = try TabTranscriber.transcribe(samples: rest, sampleRate: rate, instrument: .bass)
        expect(quiet.events.isEmpty)
        expect(quiet.text.isEmpty)
        expectThrows(try TabTranscriber.transcribe(samples: rest, sampleRate: rate,
                                                   instrument: .bass, isCancelled: { true }))
    }

    private func pluckedNote(_ midi: Int, sampleRate: Int, duration: Double) -> [Float] {
        let frequency = 440 * pow(2, Double(midi - 69) / 12)
        return (0..<Int(Double(sampleRate) * duration)).map { index in
            let t = Double(index) / Double(sampleRate)
            let phase = 2 * Double.pi * frequency * t
            let sound = sin(phase) * 0.13 + sin(2 * phase) * 0.21 + sin(3 * phase) * 0.07
            let envelope = min(1, t * 180) * exp(-5 * t)
            return Float(sound * envelope)
        }
    }
}
