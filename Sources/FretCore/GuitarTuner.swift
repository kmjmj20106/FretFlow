import Foundation

public struct GuitarString: Identifiable, Hashable, Sendable {
    public let number: Int
    public let name: String
    public let midi: Int

    public var id: Int { number }
    public var frequency: Double { 440 * pow(2, Double(midi - 69) / 12) }

    public static let standard: [Self] = [
        .init(number: 6, name: "E2", midi: 40),
        .init(number: 5, name: "A2", midi: 45),
        .init(number: 4, name: "D3", midi: 50),
        .init(number: 3, name: "G3", midi: 55),
        .init(number: 2, name: "B3", midi: 59),
        .init(number: 1, name: "E4", midi: 64)
    ]

    public func cents(from measuredFrequency: Double) -> Double {
        1200 * log2(measuredFrequency / frequency)
    }

    public static func nearest(to frequency: Double) -> Self? {
        guard frequency.isFinite, frequency > 0 else { return nil }
        return standard.min { abs($0.cents(from: frequency)) < abs($1.cents(from: frequency)) }
    }
}

/// Single-note pitch estimation using the YIN difference function and interpolated period.
/// Reference: https://pubmed.ncbi.nlm.nih.gov/12002874/
public struct GuitarPitchDetector {
    public static let windowSamples = 4_096

    public init() {}

    public func frequency(samples: [Float], sampleRate: Int) -> Double? {
        guard (8_000...96_000).contains(sampleRate) else { return nil }
        let minimumLag = max(2, sampleRate / 450)
        let maximumLag = sampleRate / 60
        let comparisonCount = sampleRate / 12
        let needed = comparisonCount + maximumLag + 1
        guard samples.count >= needed else { return nil }
        let start = samples.count - needed
        let recent = samples[start...]
        guard recent.allSatisfy({ $0.isFinite }) else { return nil }

        var sum = 0.0
        var squared = 0.0
        for sample in recent {
            let value = Double(sample)
            sum += value
            squared += value * value
        }
        let mean = sum / Double(needed)
        guard squared / Double(needed) - mean * mean > 0.002 * 0.002 else { return nil }

        var normalized = [Double](repeating: 1, count: maximumLag + 2)
        var cumulative = 0.0
        for lag in 1...maximumLag + 1 {
            var difference = 0.0
            for index in start..<(start + comparisonCount) {
                let delta = Double(samples[index]) - Double(samples[index + lag])
                difference += delta * delta
            }
            cumulative += difference
            if cumulative > 0 { normalized[lag] = difference * Double(lag) / cumulative }
        }

        let threshold = 0.12
        for lag in minimumLag...maximumLag where normalized[lag] < threshold
            && normalized[lag] < normalized[lag - 1] && normalized[lag] <= normalized[lag + 1] {
            let left = normalized[lag - 1]
            let center = normalized[lag]
            let right = normalized[lag + 1]
            let offset = 0.5 * (left - right) / (left - 2 * center + right)
            return Double(sampleRate) / (Double(lag) + offset)
        }
        return nil
    }
}
