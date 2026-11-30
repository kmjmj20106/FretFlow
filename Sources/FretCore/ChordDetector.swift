import Foundation

/// Windowed FFT → spectral peaks → pitch-class profile → chord templates.
/// The FFT front end is shared with v0.1; bass evidence disambiguates sus2/sus4.
public struct ChordDetector {
    private struct SpectralPeak {
        let frequency: Double
        let amplitude: Double
        let pitchClass: Int
    }

    public init() {}

    public func analyze(samples: [Float], sampleRate: Int) -> Analysis {
        guard !samples.isEmpty, sampleRate > 0, samples.allSatisfy({ $0.isFinite }) else { return empty("invalid") }
        let rms = sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count))
        guard rms > 0.003 else { return empty("silence", rms: rms) }
        let n = samples.count >= 8192 ? 8192 : 4096
        guard samples.count >= n else { return empty("short", rms: rms) }
        var chroma = [Double](repeating: 0, count: 12)
        var noteEnergy = [Double](repeating: 0, count: 128)
        var independentSecond = [Bool](repeating: false, count: 12)
        let binWidth = Double(sampleRate) / Double(n)
        for start in stride(from: 0, through: samples.count - n, by: n / 2) {
            var real = (0..<n).map { index in
                Double(samples[start + index]) * (0.5 - 0.5 * cos(2 * .pi * Double(index) / Double(n - 1)))
            }
            var imaginary = [Double](repeating: 0, count: n)
            fft(real: &real, imaginary: &imaginary)
            let magnitude = (0..<(n / 2)).map { sqrt(real[$0] * real[$0] + imaginary[$0] * imaginary[$0]) }
            let low = max(2, Int(65 * Double(n) / Double(sampleRate)))
            let high = min(n / 2 - 2, Int(1500 * Double(n) / Double(sampleRate)))
            guard low < high else { continue }
            let peak = magnitude[low...high].max() ?? 1
            var peaks = [SpectralPeak]()
            for bin in low...high where magnitude[bin] > peak * 0.035 && magnitude[bin] > magnitude[bin - 1] && magnitude[bin] >= magnitude[bin + 1] {
                let a = log(max(magnitude[bin-1], 1e-12))
                let b = log(max(magnitude[bin], 1e-12))
                let c = log(max(magnitude[bin+1], 1e-12))
                let denominator = a - 2 * b + c
                let offset = abs(denominator) > 1e-12 ? min(0.5, max(-0.5, 0.5 * (a - c) / denominator)) : 0
                let frequency = (Double(bin) + offset) * binWidth
                let midi = 69 + 12 * log2(frequency / 440)
                let nearest = midi.rounded()
                let distance = abs(midi - nearest)
                guard distance < 0.42 else { continue }
                let pitchClass = (Int(nearest) % 12 + 12) % 12
                peaks.append(.init(frequency: frequency, amplitude: magnitude[bin], pitchClass: pitchClass))
                let tuningWeight = 1 - distance / 0.6
                let frequencyWeight = pow(220 / max(110, frequency), 0.32)
                let energy = pow(magnitude[bin], 0.8) * tuningWeight * frequencyWeight
                chroma[pitchClass] += energy
                if (0..<128).contains(Int(nearest)) { noteEnergy[Int(nearest)] += energy }
            }
            for (index, note) in peaks.enumerated() {
                let root = (note.pitchClass + 10) % 12
                let minimumAmplitude = peak * 0.16
                guard !independentSecond[root], note.amplitude >= minimumAmplitude else { continue }
                if hasIndependentSecond(note, in: peaks.prefix(index), root: root, minimumAmplitude: minimumAmplitude, binWidth: binWidth) {
                    independentSecond[root] = true
                }
            }
        }
        let maximum = chroma.max() ?? 0
        guard maximum > 0 else { return empty("uncertain", rms: rms) }
        chroma = chroma.map { $0 / maximum }
        let norm = sqrt(chroma.reduce(0) { $0 + $1 * $1 })
        let strongestNote = noteEnergy.max() ?? 0
        let bass = (36...76).first { noteEnergy[$0] > strongestNote * 0.22 }.map { $0 % 12 }
        var candidates = [Candidate]()
        func score(root: Int, intervals: [Int]) -> Double {
                let notes = intervals.map { (root + $0) % 12 }
                let sum = notes.reduce(0.0) { $0 + chroma[$1] }
                let cosine = sum / (sqrt(Double(notes.count)) * max(norm, 1e-12))
                let coverage = notes.map { chroma[$0] }.min() ?? 0
                let match = cosine * (0.72 + 0.28 * min(1, coverage / 0.3))
                // A clearly present fourth tone distinguishes e.g. Gmaj7 from G,
                // even when the open G/B strings are louder than the single F#.
                let extraTone = intervals.count > 3 ? 0.05 * min(1, coverage / 0.35) : 0
                return (match + extraTone + (bass == root ? 0.07 : 0)) / 1.12
        }
        for chord in ChordLibrary.all {
            if (chord.quality == .add9 || chord.quality == .sus2) && !independentSecond[chord.root] { continue }
            var value = score(root: chord.root, intervals: chord.quality.intervals)
            // Common guitar voicings such as x32310 (C7) omit the perfect fifth.
            if chord.quality.isSeventh {
                value = max(value, score(root: chord.root, intervals: chord.quality.intervals.filter { $0 != 7 }) - 0.015)
            }
            candidates.append(.init(chord: chord.id, score: value))
        }
        // Keep unsupported diminished/augmented patterns from being forced into a major/minor name.
        for root in 0..<12 {
            for (suffix, intervals) in [("dim", [0,3,6]), ("aug", [0,4,8]), ("mMaj7", [0,3,7,11])] {
                candidates.append(.init(chord: ChordLibrary.rootNames[root] + suffix, score: score(root: root, intervals: intervals)))
            }
        }
        candidates.sort { $0.score > $1.score }
        let best = candidates[0]
        let margin = best.score - candidates[1].score
        let supported = ChordLibrary.chord(best.chord) != nil
        let accepted = best.score >= 0.70 && margin >= 0.035 && supported
        return .init(chord: accepted ? best.chord : nil, similarity: best.score, margin: margin, chroma: chroma, rms: rms,
                     candidates: Array(candidates.prefix(3)), status: accepted ? "detected" : (!supported ? "unsupported" : "uncertain"))
    }

    private func hasIndependentSecond(
        _ note: SpectralPeak, in lowerPeaks: ArraySlice<SpectralPeak>,
        root: Int, minimumAmplitude: Double, binWidth: Double
    ) -> Bool {
        // Example: the third harmonic of B falls almost exactly on F♯.
        // The second or ninth must stand above the plausible overtones of the other notes.
        var overtoneCeiling = 0.0
        let tolerance = binWidth * 0.65 + note.frequency * 0.006
        for source in lowerPeaks {
            let interval = (source.pitchClass + 12 - root) % 12
            guard interval == 0 || interval == 4 || interval == 7 else { continue }
            let order = (note.frequency / source.frequency).rounded()
            guard (3...12).contains(order) else { continue }
            guard abs(note.frequency - source.frequency * order) <= tolerance else { continue }
            overtoneCeiling = max(overtoneCeiling, source.amplitude * min(0.90, 2.7 / order))
        }
        return note.amplitude - overtoneCeiling >= minimumAmplitude
    }

    private func empty(_ status: String, rms: Double = 0) -> Analysis {
        .init(chord: nil, similarity: 0, margin: 0, chroma: Array(repeating: 0, count: 12), rms: rms, candidates: [], status: status)
    }

    private func fft(real: inout [Double], imaginary: inout [Double]) {
        let n = real.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { real.swapAt(i, j); imaginary.swapAt(i, j) }
        }
        var length = 2
        while length <= n {
            let angle = -2 * Double.pi / Double(length)
            let wReal = cos(angle), wImaginary = sin(angle)
            for start in stride(from: 0, to: n, by: length) {
                var wr = 1.0, wi = 0.0
                for offset in 0..<(length / 2) {
                    let even = start + offset, odd = even + length / 2
                    let tr = wr * real[odd] - wi * imaginary[odd]
                    let ti = wr * imaginary[odd] + wi * real[odd]
                    real[odd] = real[even] - tr; imaginary[odd] = imaginary[even] - ti
                    real[even] += tr; imaginary[even] += ti
                    let nextWR = wr * wReal - wi * wImaginary
                    wi = wr * wImaginary + wi * wReal; wr = nextWR
                }
            }
            length <<= 1
        }
    }
}
