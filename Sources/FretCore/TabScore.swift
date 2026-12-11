import Foundation

public struct TabBeat: Equatable, Codable, Sendable {
    public let bpm: Double
    public let offset: Double
    public let detected: Bool

    public static func estimate(samples: [Float], sampleRate: Int) -> Self {
        guard sampleRate > 0 else { return Self(bpm: 120, offset: 0, detected: false) }
        let width = max(1, sampleRate / 50)
        let step = Double(width) / Double(sampleRate)
        var power = [Float]()
        for start in stride(from: 0, to: samples.count, by: width) {
            let frame = samples[start..<min(start + width, samples.count)]
            power.append(frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count))
        }
        let threshold = (power.max() ?? 0) * 0.025
        var attacks = [Double]()
        for index in power.indices.dropFirst(2) {
            if power[index] > threshold, power[index] > max(power[index - 1], power[index - 2]) * 1.55,
               (attacks.last ?? -1) < Double(index) * step - 0.08 {
                attacks.append(Double(index) * step)
            }
        }
        return estimate(power: power, step: step, attacks: attacks)
    }

    public static func estimate(power: [Float], step: Double, attacks: [Double]) -> Self {
        let fallback = Self(bpm: 120, offset: 0, detected: false)
        guard power.count * Int((step * 1_000).rounded()) >= 2_000, attacks.count >= 4 else { return fallback }
        let peak = power.max() ?? 0
        guard peak > 0 else { return fallback }
        let envelope = power.map { sqrt(Double(max($0 / peak, 0))) }
        var flux = [Double](repeating: 0, count: power.count)
        for index in 2..<flux.count {
            flux[index] = max(0, envelope[index] - max(envelope[index - 1], envelope[index - 2]) - 0.012)
        }
        for attack in attacks {
            let index = Int((attack / step).rounded())
            if flux.indices.contains(index) { flux[index] += 0.16 }
        }
        let total = flux.reduce(0, +)
        let energy = flux.reduce(0) { $0 + $1 * $1 }
        guard total > 0, energy > 0 else { return fallback }
        let low = Int((60 / 210 / step).rounded(.up))
        let high = min(flux.count - 1, Int((60 / 55 / step).rounded(.down)))
        guard low < high else { return fallback }
        func similarity(_ lag: Int) -> Double {
            guard (1..<flux.count).contains(lag) else { return 0 }
            return zip(flux, flux.dropFirst(lag)).reduce(0) { $0 + $1.0 * $1.1 } / energy
        }
        var best = low
        var bestScore = 0.0
        for lag in low...high {
            let bpm = 60 / (Double(lag) * step)
            let score = similarity(lag) + 0.38 * similarity(lag * 2) - 0.11 * abs(log2(bpm / 114))
            if score > bestScore { best = lag; bestScore = score }
        }
        guard bestScore > 0.11 else { return fallback }
        let a = similarity(best - 1), b = similarity(best), c = similarity(best + 1)
        let denominator = a - 2 * b + c
        let correction = denominator < -0.000001 ? min(0.5, max(-0.5, 0.5 * (a - c) / denominator)) : 0
        let period = (Double(best) + correction) * step
        var phases = [Double](repeating: 0, count: 24)
        for (index, onset) in flux.enumerated() where onset > 0 {
            let phase = Double(index) * step / period
            phases[Int(((phase - floor(phase)) * Double(phases.count)).rounded()) % phases.count] += onset
        }
        let phase = phases.indices.max { phases[$0] < phases[$1] } ?? 0
        var offset = Double(phase) / Double(phases.count) * period
        if offset > 0.025 { offset -= period }
        return Self(bpm: (60 / period * 10).rounded() / 10, offset: offset, detected: true)
    }
}

public struct TabScoreNote: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var tick: Int
    public var length: Int
    public var chord: String?
    public var frets: [Int?]
    public var slide: Bool
    public var palmMute: Bool?

    public init(tick: Int, length: Int, chord: String? = nil, frets: [Int?], slide: Bool = false) {
        id = UUID()
        self.tick = tick
        self.length = length
        self.chord = chord
        self.frets = frets
        self.slide = slide
    }
}

public struct TabScore: Codable, Equatable, Sendable {
    public static let ticksPerBeat = 4
    public static let lengths = [1, 2, 3, 4, 6, 8, 12, 16]
    public let instrument: TabInstrument
    public let duration: Double
    public var bpm: Double
    public var offset: Double
    public var tempoDetected: Bool
    public var beatsPerBar = 4
    public var notes: [TabScoreNote]

    public init(transcription: TabTranscription, referenceBeat: TabBeat? = nil) {
        let beat = referenceBeat.flatMap { $0.detected ? $0 : nil } ?? transcription.beat
        instrument = transcription.instrument
        duration = transcription.duration
        bpm = beat.bpm
        offset = beat.offset
        tempoDetected = beat.detected
        let unit = 60 / bpm / Double(Self.ticksPerBeat)
        notes = transcription.events.map { event in
            TabScoreNote(tick: max(0, Int(((event.start - beat.offset) / unit).rounded())),
                         length: Self.closestLength(event.duration / unit),
                         chord: event.chord, frets: event.frets, slide: event.slide)
        }
        sortNotes()
    }

    public var tickSeconds: Double { 60 / bpm / Double(Self.ticksPerBeat) }
    public var ticksPerBar: Int { beatsPerBar * Self.ticksPerBeat }
    public var lastTick: Int { max(tick(at: duration) + 1, notes.map { $0.tick + $0.length }.max() ?? 0) }
    public func time(for tick: Int) -> Double { offset + Double(tick) * tickSeconds }
    public func tick(at seconds: Double) -> Int { max(0, Int(floor((seconds - offset) / tickSeconds))) }

    public mutating func setTempo(_ tempo: Double) {
        guard tempo.isFinite else { return }
        let oldUnit = tickSeconds
        bpm = min(300, max(35, tempo))
        let ratio = oldUnit / tickSeconds
        for index in notes.indices {
            notes[index].tick = Int((Double(notes[index].tick) * ratio).rounded())
            notes[index].length = Self.closestLength(Double(notes[index].length) * ratio)
        }
        tempoDetected = false
        sortNotes()
    }

    public mutating func sortNotes() {
        notes.sort { $0.tick < $1.tick }
    }

    public func isValid(for instrument: TabInstrument, audioDuration: Double) -> Bool {
        self.instrument == instrument && (35...300).contains(bpm) && offset.isFinite && abs(offset) <= 3
            && duration.isFinite && abs(duration - audioDuration) <= 1
            && (2...7).contains(beatsPerBar) && notes.count <= 48_000
            && Set(notes.map(\.id)).count == notes.count
            && notes.allSatisfy { note in
                (0...16_000).contains(note.tick) && Self.lengths.contains(note.length)
                    && note.frets.count == instrument.openNotes.count
                    && note.frets.contains { $0 != nil }
                    && note.frets.allSatisfy { $0.map { (0...24).contains($0) } ?? true }
            }
    }

    public static func closestLength(_ ticks: Double) -> Int {
        lengths.min { abs(Double($0) - ticks) < abs(Double($1) - ticks) } ?? 4
    }

    public static func rhythm(_ ticks: Int) -> String {
        switch ticks {
        case 1: return "16분"
        case 2: return "8분"
        case 3: return "점8분"
        case 6: return "점4분"
        case 8: return "2분"
        case 12: return "점2분"
        case 16: return "온음표"
        default: return "4분"
        }
    }
}
