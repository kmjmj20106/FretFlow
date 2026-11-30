/// Collects overlapping microphone windows at a fixed cadence, independent of callback size.
public struct LiveAudioWindows {
    public static let sampleRate = 22_050
    public static let sampleCount = 8_192
    public static let hopSamples = 2_048

    private let ratio: Double
    private let sampleCount: Int
    private let inputWindowCount: Int
    private let inputHopCount: Int
    private var framesUntilWindow: Int
    private var buffered = [Float]()

    public init(inputRate: Double, sampleCount: Int = Self.sampleCount) {
        precondition(sampleCount >= Self.hopSamples)
        self.sampleCount = sampleCount
        ratio = inputRate / Double(Self.sampleRate)
        // Include the sample to the right of the last interpolation point.
        inputWindowCount = Int((Double(sampleCount - 1) * ratio).rounded(.up)) + 1
        inputHopCount = max(1, Int((Double(Self.hopSamples) * ratio).rounded()))
        framesUntilWindow = inputWindowCount
    }

    /// If a callback crosses several boundaries, return only the newest window.
    public mutating func append(_ samples: [Float]) -> [Float]? {
        buffered.append(contentsOf: samples)
        framesUntilWindow -= samples.count
        guard framesUntilWindow <= 0 else { return nil }

        let trailing = -framesUntilWindow % inputHopCount
        let end = buffered.count - trailing
        let start = end - inputWindowCount
        let window = (0..<sampleCount).map { index in
            let position = Double(index) * ratio
            let lower = start + Int(position)
            let upper = min(lower + 1, end - 1)
            let fraction = Float(position - Double(Int(position)))
            return buffered[lower] + (buffered[upper] - buffered[lower]) * fraction
        }

        // Keep just the overlap and any input past the last boundary for the next window.
        buffered = Array(buffered.suffix(inputWindowCount - inputHopCount + trailing))
        framesUntilWindow = inputHopCount - trailing
        return window
    }
}
