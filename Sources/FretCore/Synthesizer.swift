import Foundation

public enum Synthesizer {
    /// Deterministic plucked-string fixture. A demo input, not evidence of real-guitar accuracy.
    public static func chord(
        _ chord: GuitarChord, sampleRate: Int = 22_050, duration: Double = 0.75,
        detuneCents: Double = 0, capoFret: Int = 0
    ) -> [Float] {
        tones(midi: chord.midiNotes.map { $0 + capoFret }, sampleRate: sampleRate, duration: duration, detuneCents: detuneCents)
    }

    public static func tones(midi: [Int], sampleRate: Int = 22_050, duration: Double = 0.75, detuneCents: Double = 0) -> [Float] {
        let count = Int(Double(sampleRate) * duration)
        var samples = [Float](repeating: 0, count: count)
        for (string, note) in midi.enumerated() {
            let frequency = 440 * pow(2, (Double(note) - 69 + detuneCents / 100) / 12)
            let onset = Double(string) * 0.009
            for index in 0..<count {
                let time = Double(index) / Double(sampleRate) - onset
                guard time >= 0 else { continue }
                let attack = min(1, time / 0.006)
                var sample = 0.0
                for harmonic in 1...5 {
                    let amplitude = 1 / pow(Double(harmonic), 1.65)
                    sample += amplitude * sin(2 * .pi * frequency * Double(harmonic) * time) * exp(-time * (1.8 + Double(harmonic) * 0.35))
                }
                samples[index] += Float(sample * attack * 0.10)
            }
        }
        return samples
    }
}
