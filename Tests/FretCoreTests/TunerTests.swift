import Foundation
import FretCore

final class TunerTests {
    private let detector = GuitarPitchDetector()
    private let rate = LiveAudioWindows.sampleRate

    func testStandardStrings() {
        let expectedHz = [82.4069, 110.0, 146.8324, 195.9977, 246.9417, 329.6276]
        for (index, target) in GuitarString.standard.enumerated() {
            expectEqual(target.number, 6 - index)
            expect(abs(target.frequency - expectedHz[index]) < 0.001)
            for offset in [-32.0, 0.0, 27.0] {
                let frequency = expectedHz[index] * pow(2, offset / 1200)
                let samples = pluck(frequency: frequency, rate: rate, frames: GuitarPitchDetector.windowSamples)
                guard let pitch = detector.frequency(samples: samples, sampleRate: rate) else {
                    expect(false, "No pitch for \(target.name) at \(offset) cents")
                    continue
                }
                expectEqual(GuitarString.nearest(to: pitch)?.id, target.id)
                expect(abs(target.cents(from: pitch) - offset) < 2, "\(target.name): measured \(pitch) Hz at \(offset) cents")
            }
        }
    }

    func testLiveInput() {
        let count = GuitarPitchDetector.windowSamples
        expectNil(detector.frequency(samples: [], sampleRate: rate))
        expectNil(detector.frequency(samples: Array(repeating: 0, count: count), sampleRate: rate))
        expectNil(detector.frequency(samples: Array(repeating: 0.15, count: count), sampleRate: rate))
        expectNil(detector.frequency(samples: Array(repeating: .nan, count: count), sampleRate: rate))
        var seed: UInt64 = 17
        let noise = (0..<count).map { _ in
            seed = seed &* 6364136223846793005 &+ 1
            return Float(Double(seed >> 32) / Double(UInt32.max) - 0.5) * 0.20
        }
        expectNil(detector.frequency(samples: noise, sampleRate: rate))
        let chord = Synthesizer.chord(ChordLibrary.chord("E")!)
        expectNil(detector.frequency(samples: chord, sampleRate: rate))

        for inputRate in [44_100, 48_000] {
            let signal = pluck(frequency: 82.4069, rate: inputRate, frames: inputRate / 3)
            var windows = LiveAudioWindows(inputRate: Double(inputRate), sampleCount: count)
            var firstReading: (frame: Int, frequency: Double)?
            for start in stride(from: 0, to: signal.count, by: 1024) {
                let end = min(start + 1024, signal.count)
                if let window = windows.append(Array(signal[start..<end])),
                   let frequency = detector.frequency(samples: window, sampleRate: rate) {
                    firstReading = (end, frequency)
                    break
                }
            }
            guard let firstReading else {
                expect(false, "No pitch at input rate \(inputRate)")
                continue
            }
            expect(Double(firstReading.frame) / Double(inputRate) < 0.22)
            expect(abs(firstReading.frequency - 82.4069) < 0.10)
        }
    }

    private func pluck(frequency: Double, rate: Int, frames: Int) -> [Float] {
        (0..<frames).map { index in
            let time = Double(index) / Double(rate)
            let phase = 2 * Double.pi * frequency * time
            let partials = 0.38 * sin(phase) + 0.8 * sin(2 * phase + 0.2) + 0.2 * sin(3 * phase)
            return Float(partials * 0.12 * min(1, time / 0.004) * exp(-3 * time))
        }
    }
}
