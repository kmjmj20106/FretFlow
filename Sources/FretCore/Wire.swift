import Foundation

public enum WireError: Error, LocalizedError {
    case invalidLength, malformed, invalidAudio
    public var errorDescription: String? {
        switch self {
        case .invalidLength: return "허용 범위를 벗어난 TCP 프레임 길이입니다."
        case .malformed: return "올바르지 않은 오디오 프레임입니다."
        case .invalidAudio: return "지원하지 않는 오디오 형식입니다."
        }
    }
}

/// TCP is a byte stream. Keep partial frames until their full payload arrives.
public struct FrameDecoder {
    public static let maximumLength = 1_048_576
    private var buffer = Data()
    public init() {}
    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var frames = [Data]()
        while buffer.count >= 4 {
            let length = Int(buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
            guard length > 0, length <= Self.maximumLength else { buffer.removeAll(); throw WireError.invalidLength }
            guard buffer.count >= 4 + length else { break }
            frames.append(Data(buffer.dropFirst(4).prefix(length)))
            buffer = Data(buffer.dropFirst(4 + length))
        }
        return frames
    }
}

public enum Wire {
    public static func frame(_ body: Data) -> Data {
        var length = UInt32(body.count).bigEndian
        var result = withUnsafeBytes(of: &length) { Data($0) }
        result.append(body)
        return result
    }

    /// Body: kind (1), sequence (4, BE), sample rate (4, BE), PCM Float32 LE.
    public static func audio(sequence: UInt32, sampleRate: Int, samples: [Float]) -> Data {
        var body = Data([1])
        for value in [sequence, UInt32(sampleRate)] {
            var big = value.bigEndian
            withUnsafeBytes(of: &big) { body.append(contentsOf: $0) }
        }
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { body.append(contentsOf: $0) }
        }
        return frame(body)
    }

    public static func decodeAudio(_ body: Data) throws -> (sequence: UInt32, sampleRate: Int, samples: [Float]) {
        let bytes = [UInt8](body)
        guard bytes.count >= 9, bytes[0] == 1, (bytes.count - 9).isMultiple(of: 4) else { throw WireError.malformed }
        let sequence = bytes[1..<5].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let rate = Int(bytes[5..<9].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
        let count = (bytes.count - 9) / 4
        guard (8_000...96_000).contains(rate), (4_096...65_536).contains(count) else { throw WireError.invalidAudio }
        var samples = [Float](); samples.reserveCapacity(count)
        for index in stride(from: 9, to: bytes.count, by: 4) {
            let bits = UInt32(bytes[index]) | (UInt32(bytes[index+1]) << 8) | (UInt32(bytes[index+2]) << 16) | (UInt32(bytes[index+3]) << 24)
            let sample = Float(bitPattern: bits)
            guard sample.isFinite, abs(sample) <= 8 else { throw WireError.invalidAudio }
            samples.append(sample)
        }
        return (sequence, rate, samples)
    }
}

public struct Candidate: Codable, Sendable {
    public let chord: String
    public let score: Double
    public init(chord: String, score: Double) { self.chord = chord; self.score = score }
}

public struct Analysis: Codable, Sendable {
    public let chord: String?
    /// Similarity score, NOT a calibrated probability.
    public let similarity: Double
    public let margin: Double
    public let chroma: [Double]
    public let rms: Double
    public let candidates: [Candidate]
    public let status: String
    public init(chord: String?, similarity: Double, margin: Double, chroma: [Double], rms: Double, candidates: [Candidate], status: String) {
        self.chord = chord; self.similarity = similarity; self.margin = margin
        self.chroma = chroma; self.rms = rms; self.candidates = candidates; self.status = status
    }
}

public struct ServerResponse: Codable, Sendable {
    public let sequence: UInt32
    public let analysis: Analysis?
    public let processingMs: Double
    public let receivedBytes: Int
    public let error: String?
    public init(sequence: UInt32, analysis: Analysis?, processingMs: Double, receivedBytes: Int, error: String? = nil) {
        self.sequence = sequence; self.analysis = analysis; self.processingMs = processingMs
        self.receivedBytes = receivedBytes; self.error = error
    }
}
