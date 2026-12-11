import Foundation
import Accelerate

/// Windowed FFT → spectral peaks → pitch-class profile → chord templates.
/// Bass evidence disambiguates sus2/sus4.
public struct ChordDetector {
    private static let shortFFT = FFTPlan(exponent: 12)
    private static let longFFT = FFTPlan(exponent: 13)

    /// Cache the FFT weights and Hann window. Buffers are private to each call.
    private final class FFTPlan {
        let size: Int
        private let exponent: vDSP_Length
        private let weights: FFTSetupD
        private let window: [Double]

        init(exponent: vDSP_Length) {
            let size = 1 << exponent
            guard let weights = vDSP_create_fftsetupD(exponent, FFTRadix(kFFTRadix2)) else {
                preconditionFailure("Could not allocate the chord FFT")
            }
            self.exponent = exponent
            self.size = size
            self.weights = weights
            self.window = (0..<size).map {
                0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size - 1))
            }
        }

        deinit { vDSP_destroy_fftsetupD(weights) }

        func magnitudes(_ samples: [Float], start: Int, binCount: Int) -> [Double] {
            var real = (0..<size).map { Double(samples[start + $0]) * window[$0] }
            var imaginary = [Double](repeating: 0, count: size)
            var magnitudes = [Double](repeating: 0, count: binCount)
            real.withUnsafeMutableBufferPointer { realBuffer in
                imaginary.withUnsafeMutableBufferPointer { imaginaryBuffer in
                    var spectrum = DSPDoubleSplitComplex(realp: realBuffer.baseAddress!, imagp: imaginaryBuffer.baseAddress!)
                    vDSP_fft_zipD(weights, &spectrum, 1, exponent, FFTDirection(FFT_FORWARD))
                    vDSP_zvabsD(&spectrum, 1, &magnitudes, 1, vDSP_Length(binCount))
                }
            }
            return magnitudes
        }
    }

    private struct SpectralPeak {
        let frequency: Double
        let amplitude: Double
        let pitchClass: Int
    }

    private struct Spectrum {
        let peaks: [SpectralPeak]
        let strongestAmplitude: Double
    }

    public init() {}

    public func analyze(samples: [Float], sampleRate: Int) -> Analysis {
        guard !samples.isEmpty, sampleRate > 0, samples.allSatisfy({ $0.isFinite }) else { return empty("invalid") }
        let rms = sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count))
        guard rms > 0.003 else { return empty("silence", rms: rms) }
        guard samples.count >= 4096 else { return empty("short", rms: rms) }
        let plan = samples.count >= 8192 ? Self.longFFT : Self.shortFFT
        let n = plan.size
        var chroma = [Double](repeating: 0, count: 12)
        var noteEnergy = [Double](repeating: 0, count: 128)
        var spectra = [Spectrum]()
        let binWidth = Double(sampleRate) / Double(n)
        let low = max(2, Int(65 * Double(n) / Double(sampleRate)))
        let high = min(n / 2 - 2, Int(1500 * Double(n) / Double(sampleRate)))
        guard low < high else { return empty("uncertain", rms: rms) }
        for start in stride(from: 0, through: samples.count - n, by: n / 2) {
            let magnitude = plan.magnitudes(samples, start: start, binCount: high + 2)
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
            spectra.append(Spectrum(peaks: peaks, strongestAmplitude: peak))
        }
        let maximum = chroma.max() ?? 0
        guard maximum > 0 else { return empty("uncertain", rms: rms) }
        chroma = chroma.map { $0 / maximum }
        let norm = sqrt(chroma.reduce(0) { $0 + $1 * $1 })
        let strongestNote = noteEnergy.max() ?? 0
        let bass = (36...76).first { noteEnergy[$0] > strongestNote * 0.22 }.map { $0 % 12 }
        var candidates = [Candidate]()
        func score(root: Int, intervals: [Int]) -> Double {
            var sum = 0.0
            var coverage = 1.0
            for interval in intervals {
                let strength = chroma[(root + interval) % 12]
                sum += strength
                coverage = min(coverage, strength)
            }
            let cosine = sum / (sqrt(Double(intervals.count)) * max(norm, 1e-12))
            let match = cosine * (0.72 + 0.28 * min(1, coverage / 0.3))
            // A clearly present fourth tone distinguishes Gmaj7 from G.
            let extraTone = intervals.count > 3 ? 0.05 * min(1, coverage / 0.35) : 0
            return (match + extraTone + (bass == root ? 0.07 : 0)) / 1.12
        }
        for chord in ChordLibrary.all {
            if let interval = definingExtension(of: chord.quality),
               !hasIndependentTone(interval, root: chord.root, third: chord.isMinor ? 3 : 4, in: spectra, binWidth: binWidth) {
                continue
            }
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
                if suffix == "mMaj7" && !hasIndependentTone(11, root: root, third: 3, in: spectra, binWidth: binWidth) {
                    continue
                }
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

    private func definingExtension(of quality: ChordQuality) -> Int? {
        switch quality {
        case .add9, .sus2: return 2
        case .dominant7, .minor7: return 10
        case .major7: return 11
        default: return nil
        }
    }

    private func hasIndependentTone(
        _ interval: Int, root: Int, third: Int, in spectra: [Spectrum], binWidth: Double
    ) -> Bool {
        let pitchClass = (root + interval) % 12
        let isSecond = interval == 2
        for spectrum in spectra {
            let minimumAmplitude = spectrum.strongestAmplitude * (interval == 11 ? 0.21 : 0.16)
            let lowestRoot = spectrum.peaks.first {
                $0.pitchClass == root && $0.amplitude >= spectrum.strongestAmplitude * 0.15
            }
            for (index, peak) in spectrum.peaks.enumerated()
                where peak.pitchClass == pitchClass && peak.amplitude >= minimumAmplitude {
                // A strong seventh close to the root can coincide with another
                // string's harmonic, as in Gmaj7 even when shifted by a capo.
                if !isSecond, let lowestRoot, peak.frequency < 4 * lowestRoot.frequency,
                   peak.amplitude >= spectrum.strongestAmplitude * 0.75 {
                    return true
                }
                // An E string's third harmonic can be louder than its fundamental
                // and fall on B, turning an ordinary C into Cmaj7 in raw chroma.
                var overtoneCeiling = 0.0
                let tolerance = binWidth * 0.65 + peak.frequency * 0.006
                let thirdHarmonicLimit = isSecond ? (peak.frequency < 500 ? 0.90 : 1.5) : 1.85
                for source in spectrum.peaks.prefix(index) {
                    let degree = (source.pitchClass + 12 - root) % 12
                    guard degree == 0 || degree == third || degree == 7 else { continue }
                    let order = (peak.frequency / source.frequency).rounded()
                    guard (3...12).contains(order),
                          abs(peak.frequency - source.frequency * order) <= tolerance else { continue }
                    let envelope = thirdHarmonicLimit * 3 / order
                    var sourceAmplitude = source.amplitude
                    if isSecond && order == 3 {
                        let octaveFrequency = source.frequency * 2
                        let octaveTolerance = binWidth * 0.65 + octaveFrequency * 0.006
                        for octave in spectrum.peaks.prefix(index)
                            where octave.pitchClass == source.pitchClass &&
                                  abs(octave.frequency - octaveFrequency) <= octaveTolerance {
                            // The pickup can suppress the fundamental while preserving its octave.
                            sourceAmplitude = max(sourceAmplitude, octave.amplitude * 0.65)
                        }
                    }
                    overtoneCeiling = max(overtoneCeiling, sourceAmplitude * envelope)
                }
                if peak.amplitude - overtoneCeiling >= minimumAmplitude { return true }
            }
        }
        return false
    }

    private func empty(_ status: String, rms: Double = 0) -> Analysis {
        .init(chord: nil, similarity: 0, margin: 0, chroma: Array(repeating: 0, count: 12), rms: rms, candidates: [], status: status)
    }

}
