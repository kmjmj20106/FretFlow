import Foundation

/// A bar rendered to PCM so the click spacing follows the audio clock.
public struct MetronomePattern {
    public static let tempos = 40...240
    public static let beatsPerBar = 4
    public static let sampleRate = 22_050
    public let bpm: Int

    public init(bpm: Int) { self.bpm = min(Self.tempos.upperBound, max(Self.tempos.lowerBound, bpm)) }
    public var beatDuration: Double { 60 / Double(bpm) }
    public var barDuration: Double { beatDuration * Double(Self.beatsPerBar) }

    public func beat(at playbackTime: Double) -> Int {
        let phase = max(0, playbackTime).truncatingRemainder(dividingBy: barDuration)
        return min(Self.beatsPerBar - 1, Int(phase / beatDuration))
    }

    public func samples() -> [Float] {
        let rate = Double(Self.sampleRate)
        let clickFrames = Int(rate * 0.022)
        var samples = [Float](repeating: 0, count: Int((barDuration * rate).rounded()))
        for beat in 0..<Self.beatsPerBar {
            let start = Int((Double(beat) * beatDuration * rate).rounded())
            let frequency = beat == 0 ? 3_200.0 : 2_400.0
            let gain = beat == 0 ? 0.35 : 0.22
            for frame in 0..<clickFrames {
                let envelope = sin(.pi * Double(frame) / Double(clickFrames - 1))
                samples[start + frame] = Float(gain * envelope * envelope * sin(2 * .pi * frequency * Double(frame) / rate))
            }
        }
        return samples
    }
}
