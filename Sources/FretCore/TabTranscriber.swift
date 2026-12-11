import Accelerate
import Foundation

public enum TabInstrument: String, Codable, Sendable {
    case guitar
    case bass

    public var openNotes: [Int] {
        self == .guitar ? GuitarString.standard.map(\.midi) : [28, 33, 38, 43]
    }

    public var stringNames: [String] {
        self == .guitar ? ["E", "A", "D", "G", "B", "e"] : ["E", "A", "D", "G"]
    }
}

public struct TabEvent: Equatable, Sendable {
    public let start: Double
    public let duration: Double
    public let midi: Int?
    public let chord: String?
    /// Low to high. A nil fret leaves the string silent.
    public let frets: [Int?]
    public var slide = false
}

public struct TabTranscription: Sendable {
    public let instrument: TabInstrument
    public let duration: Double
    public let events: [TabEvent]
    public let beat: TabBeat

    /// Timestamped TAB. Times preserve the recording instead of assuming a tempo.
    public var text: String {
        guard !events.isEmpty else { return "" }
        let name = instrument == .guitar ? "Guitar" : "Bass"
        var sections = ["\(name) TAB · standard tuning · \(Self.seconds(duration)) seconds"]
        let strings = instrument.stringNames
        for start in stride(from: 0, to: events.count, by: 8) {
            let columns = events[start..<min(start + 8, events.count)]
            var lines = ["Time(s) |" + columns.map { Self.cell(Self.seconds($0.start), fill: " ") }.joined()]
            lines.append("Hold(s) |" + columns.map { Self.cell(Self.seconds($0.duration), fill: " ") }.joined())
            if columns.contains(where: { $0.chord != nil }) {
                lines.append("Chord   |" + columns.map { Self.cell($0.chord ?? "", fill: " ") }.joined())
            }
            for string in strings.indices.reversed() {
                let tab = columns.map { event in
                    Self.cell(event.frets[string].map(String.init) ?? "", fill: "-")
                }.joined()
                lines.append("\(strings[string])       |\(tab)|")
            }
            sections.append(lines.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func cell(_ value: String, fill: String) -> String {
        let padding = max(0, 8 - value.count)
        return String(repeating: fill, count: padding / 2) + value
            + String(repeating: fill, count: padding - padding / 2)
    }
}

public enum TabTranscriptionError: LocalizedError {
    case invalidAudio
    case tooLong
    case analysisUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidAudio: return "타브를 만들 수 있는 오디오가 아니에요."
        case .tooLong: return "타브는 8분 이하의 음원에서 만들 수 있어요."
        case .analysisUnavailable: return "음높이 분석기를 시작할 수 없어요."
        }
    }
}

public enum TabTranscriber {
    public static let maximumSeconds = 480
    /// Estimates monophonic notes and adds stable, supported guitar chord shapes.
    /// The pitches and positions are suggestions; audio alone does not encode a string or fret.
    public static func transcribe(
        samples: [Float], sampleRate: Int, instrument: TabInstrument,
        progress: (Double) -> Void = { _ in },
        isCancelled: () -> Bool = { false }
    ) throws -> TabTranscription {
        guard !samples.isEmpty, (8_000...192_000).contains(sampleRate),
              samples.allSatisfy(\.isFinite) else { throw TabTranscriptionError.invalidAudio }
        guard samples.count <= sampleRate * maximumSeconds else { throw TabTranscriptionError.tooLong }
        if isCancelled() { throw CancellationError() }
        progress(0)
        let duration = Double(samples.count) / Double(sampleRate)
        let rate = min(sampleRate, 11_025)
        let signal = try downsample(samples, from: sampleRate, to: rate, isCancelled: isCancelled)
        let tuning = instrument.openNotes
        let peak = signal.lazy.map(abs).max() ?? 0
        let floor = max(0.00035, min(0.002, peak * 0.016))
        let hop = rate / 50
        let step = Double(hop) / Double(rate)
        guard let detector = FastPitch(rate: rate, lowMIDI: tuning[0], highMIDI: tuning[tuning.count - 1] + 24) else {
            throw TabTranscriptionError.analysisUnavailable
        }
        var notes = [Int?]()
        var active = [Bool]()
        var power = [Float]()
        var pitches = [Double?]()
        for (frame, center) in stride(from: 0, to: signal.count, by: hop).enumerated() {
            if frame.isMultiple(of: 64) {
                if isCancelled() { throw CancellationError() }
                progress(0.1 + Double(center) / Double(signal.count) * 0.55)
            }
            let observation = detector.analyze(signal, center: center, hop: hop, floor: floor)
            notes.append(observation.midi)
            pitches.append(observation.pitch)
            active.append(observation.active)
            power.append(observation.power)
        }
        let mono = smoothIsolatedFrames(notes)
        var noteRuns = runs(mono, step: step, duration: duration, minimumFrames: 2)
        noteRuns = splitRepeatedNotes(noteRuns, power: power, step: step, floor: floor)
        var chords = [TabEvent]()
        if instrument == .guitar, signal.count >= 4_096 {
            chords = try scanChords(signal, rate: rate, hop: hop, active: active,
                                    notes: mono, duration: duration, progress: progress, isCancelled: isCancelled)
            var nextChord = 0
            noteRuns = noteRuns.filter { note in
                while nextChord < chords.count, chords[nextChord].start + chords[nextChord].duration <= note.start {
                    nextChord += 1
                }
                guard nextChord < chords.count else { return true }
                let chord = chords[nextChord]
                let shared = min(note.end, chord.start + chord.duration) - max(note.start, chord.start)
                return shared < note.duration * 0.5
            }
        }
        if isCancelled() { throw CancellationError() }
        let slides = noteRuns.indices.map {
            $0 > 0 && isSlide(from: noteRuns[$0 - 1], to: noteRuns[$0], pitches: pitches, power: power, step: step)
        }
        let fingering = choosePositions(noteRuns, tuning: tuning, slides: slides)
        let events = (fingering + chords).sorted { $0.start < $1.start }
        let beat = TabBeat.estimate(power: power, step: step, attacks: events.map(\.start))
        progress(1)
        return TabTranscription(instrument: instrument, duration: duration, events: events, beat: beat)
    }

    private static func downsample(_ input: [Float], from nativeRate: Int, to rate: Int,
                                   isCancelled: () -> Bool) throws -> [Float] {
        guard rate != nativeRate else { return input }
        let ratio = Double(nativeRate) / Double(rate)
        let count = Int(Double(input.count) / ratio)
        var result = [Float]()
        result.reserveCapacity(count)
        // Integrate the input over each output sample period to attenuate high-frequency aliases.
        for sample in 0..<count {
            if sample.isMultiple(of: 32_768), isCancelled() { throw CancellationError() }
            let start = Double(sample) * ratio
            let end = min(Double(sample + 1) * ratio, Double(input.count))
            let first = Int(start)
            let last = Int(end)
            var sum = Double(input[first]) * (Double(first + 1) - start)
            for i in (first + 1)..<last { sum += Double(input[i]) }
            if last < input.count { sum += Double(input[last]) * (end - Double(last)) }
            result.append(Float(sum / (end - start)))
        }
        return result
    }

    private struct Run<Value> {
        let value: Value
        let start: Double
        let end: Double
        var duration: Double { end - start }
    }

    private static func runs<Value: Equatable>(
        _ values: [Value?], step: Double, duration: Double, minimumFrames: Int
    ) -> [Run<Value>] {
        var found = [Run<Value>]()
        var from = 0
        while from < values.count {
            var end = from + 1
            let value = values[from]
            while end < values.count && values[end] == value { end += 1 }
            if let value, end - from >= minimumFrames {
                let startTime = max(0, (Double(from) - 0.5) * step)
                let endTime = min(duration, (Double(end) - 0.5) * step)
                found.append(.init(value: value, start: startTime, end: endTime))
            }
            from = end
        }
        return found
    }

    private static func smoothIsolatedFrames<Value: Equatable>(_ values: [Value?]) -> [Value?] {
        guard values.count > 2 else { return values }
        var smoothed = values
        for index in 1..<(values.count - 1) {
            if let before = values[index - 1], before == values[index + 1] { smoothed[index] = before }
        }
        return smoothed
    }

    private static func splitRepeatedNotes(
        _ notes: [Run<Int>], power: [Float], step: Double, floor: Float
    ) -> [Run<Int>] {
        notes.flatMap { note -> [Run<Int>] in
            let first = max(3, Int(ceil((note.start + 0.10) / step)))
            let last = min(power.count - 2, Int(((note.end - 0.065) / step).rounded(.down)))
            guard first <= last else { return [note] }
            var result = [Run<Int>]()
            var start = note.start
            for frame in first...last {
                let time = (Double(frame) - 0.5) * step
                let previous = max(power[frame - 1], power[frame - 2], power[frame - 3])
                // Require a clear increase after the preceding note has decayed.
                guard time - start >= 0.09, power[frame] > max(previous * 4.8, floor * floor * 20),
                      power[frame + 1] > previous * 2 else { continue }
                result.append(.init(value: note.value, start: start, end: time))
                start = time
            }
            result.append(.init(value: note.value, start: start, end: note.end))
            return result
        }
    }

    private static func scanChords(
        _ signal: [Float], rate: Int, hop: Int, active: [Bool], notes: [Int?], duration: Double,
        progress: (Double) -> Void, isCancelled: () -> Bool
    ) throws -> [TabEvent] {
        let detector = ChordDetector()
        let framesPerChord = 4
        let size = 4_096
        var labels = [String?]()
        for frame in stride(from: 0, to: notes.count, by: framesPerChord) {
            if frame.isMultiple(of: 64) {
                if isCancelled() { throw CancellationError() }
                progress(0.65 + Double(frame) / Double(notes.count) * 0.32)
            }
            // Avoid reinterpreting a sustained single note or a quiet gap as a chord.
            let neighborhood = max(0, frame - 2)...min(notes.count - 1, frame + 2)
            let polyphonicFrames = neighborhood.filter { active[$0] && notes[$0] == nil }.count
            guard polyphonicFrames >= min(3, neighborhood.count) else { labels.append(nil); continue }
            let center = frame * hop
            let start = center - size / 2
            let end = start + size
            // Distinct centers must use distinct audio windows, even at a file boundary.
            var window = [Float](repeating: 0, count: max(0, -start))
            window.append(contentsOf: signal[max(0, start)..<min(signal.count, end)])
            if window.count < size { window.append(contentsOf: repeatElement(0, count: size - window.count)) }
            labels.append(detector.analyze(samples: window, sampleRate: rate).chord)
        }
        // Require around a quarter second of consistent chord evidence. Short strum attacks
        // can suggest a different voicing while the remaining strings are still arriving.
        return runs(smoothIsolatedFrames(labels), step: Double(framesPerChord * hop) / Double(rate),
                    duration: duration, minimumFrames: 3).compactMap { run in
            guard let chord = ChordLibrary.chord(run.value) else { return nil }
            return TabEvent(start: run.start, duration: run.duration, midi: nil, chord: chord.id,
                            frets: chord.frets.map { $0 < 0 ? nil : $0 })
        }
    }

    private struct Position {
        let string: Int
        let fret: Int
        var cost: Double { 0.035 * Double(fret) + 0.19 * Double(max(0, fret - 17)) }

        func distance(to next: Position) -> Double {
            // An open string allows the hand to move without a fretted slide.
            let hand = fret == 0 || next.fret == 0 ? 0 : abs(fret - next.fret)
            return 0.54 * Double(hand) + 0.52 * Double(abs(string - next.string))
        }
    }

    private static func isSlide(from previous: Run<Int>, to next: Run<Int>, pitches: [Double?],
                                power: [Float], step: Double) -> Bool {
        let distance = abs(next.value - previous.value)
        guard (1...12).contains(distance), next.start - previous.end < 0.085 else { return false }
        let boundary = Int((next.start / step).rounded())
        let first = max(0, boundary - 4)
        let last = min(pitches.count - 1, boundary + 4)
        let direction = next.value > previous.value ? 1.0 : -1.0
        let travel = (first...last).compactMap { pitches[$0].map { ($0 - Double(previous.value)) * direction } }
        let inside = travel.filter { $0 > 0.18 && $0 < Double(distance) - 0.18 }
        guard travel.count >= 5, inside.count >= 2, power[boundary] < max(power[first], power[last]) * 2.8 else { return false }
        let backwards = zip(travel, travel.dropFirst()).filter { $1 < $0 - 0.38 }.count
        return backwards <= 1 && (inside.max() ?? 0) - (inside.min() ?? 0) >= 0.20
    }

    private static func choosePositions(_ notes: [Run<Int>], tuning: [Int], slides: [Bool]) -> [TabEvent] {
        guard !notes.isEmpty else { return [] }
        let choices = notes.map { note in
            tuning.enumerated().compactMap { string, open -> Position? in
                let fret = note.value - open
                return (0...24).contains(fret) ? Position(string: string, fret: fret) : nil
            }
        }
        var costs = choices[0].map(\.cost)
        var parents = [[Int]]()
        for index in 1..<choices.count {
            let samePhrase = notes[index].start - notes[index - 1].end < 0.65
            var newCosts = [Double]()
            var options = [Int]()
            for candidate in choices[index] {
                var best = Double.infinity
                var bestIndex = 0
                for (prior, position) in choices[index - 1].enumerated() {
                    let movement = samePhrase ? position.distance(to: candidate) : 0.0
                    let slidePenalty = slides[index] && (position.string != candidate.string || position.fret == 0)
                        ? 8.0 : 0.0
                    let cost = costs[prior] + candidate.cost + movement + slidePenalty
                    if cost < best { best = cost; bestIndex = prior }
                }
                newCosts.append(best)
                options.append(bestIndex)
            }
            costs = newCosts
            parents.append(options)
        }
        var index = costs.indices.min(by: { costs[$0] < costs[$1] }) ?? 0
        var result = [TabEvent]()
        for noteIndex in notes.indices.reversed() {
            let note = notes[noteIndex]
            let position = choices[noteIndex][index]
            var frets = [Int?](repeating: nil, count: tuning.count)
            frets[position.string] = position.fret
            let previous = noteIndex > 0 ? choices[noteIndex - 1][parents[noteIndex - 1][index]] : nil
            let slide = slides[noteIndex] && previous?.string == position.string && previous?.fret != 0 && position.fret != 0
            result.append(.init(start: note.start, duration: note.duration, midi: note.value,
                                chord: nil, frets: frets, slide: slide))
            if noteIndex > 0 { index = parents[noteIndex - 1][index] }
        }
        return result.reversed()
    }
}

/// FFT autocorrelation yields the whole normalized difference curve in one transform pair.
/// The first convincing trough avoids blindly doubling the period of a clear note.
private final class FastPitch {
    private static let length = 1_024
    private static let transformLength = 2 * length
    private let forward: vDSP_DFT_Setup
    private let inverse: vDSP_DFT_Setup
    private let rate: Int
    private let lowMIDI: Int
    private let highMIDI: Int
    private let minimumLag: Int
    private let maximumLag: Int
    private var input = [Float](repeating: 0, count: transformLength)
    private let zero = [Float](repeating: 0, count: transformLength)
    private var real = [Float](repeating: 0, count: transformLength)
    private var imaginary = [Float](repeating: 0, count: transformLength)
    private var energy = [Float](repeating: 0, count: length + 1)
    private var normalized: [Float]

    init?(rate: Int, lowMIDI: Int, highMIDI: Int) {
        let size = vDSP_Length(Self.transformLength)
        guard let forward = vDSP_DFT_zop_CreateSetup(nil, size, .FORWARD) else { return nil }
        guard let inverse = vDSP_DFT_zop_CreateSetup(nil, size, .INVERSE) else {
            vDSP_DFT_DestroySetup(forward)
            return nil
        }
        self.forward = forward
        self.inverse = inverse
        self.rate = rate
        self.lowMIDI = lowMIDI
        self.highMIDI = highMIDI
        minimumLag = max(3, Int(Double(rate) / Self.frequency(for: Double(highMIDI) + 0.6)))
        maximumLag = min(Self.length / 2, Int(ceil(Double(rate) / Self.frequency(for: Double(lowMIDI) - 0.6))))
        normalized = [Float](repeating: 1, count: maximumLag + 2)
    }

    deinit {
        vDSP_DFT_DestroySetup(forward)
        vDSP_DFT_DestroySetup(inverse)
    }

    private static func frequency(for midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    func analyze(_ signal: [Float], center: Int, hop: Int, floor: Float) -> (midi: Int?, pitch: Double?, active: Bool, power: Float) {
        // Read pitch over a longer frame but place the result only where its central slice has audio.
        let localStart = max(0, center - hop / 2)
        let localEnd = min(signal.count, max(center + 1, center + hop / 2))
        var localSum: Float = 0
        var localPower: Float = 0
        for i in localStart..<localEnd {
            let value = signal[i]
            localSum += value
            localPower += value * value
        }
        let localCount = Float(localEnd - localStart)
        let localMean = localSum / localCount
        let power = max(0, localPower / localCount - localMean * localMean)
        guard power > floor * floor else { return (nil, nil, false, power) }

        let length = Self.length
        let frameStart = center - length / 2
        var mean: Float = 0
        for i in 0..<length {
            let source = frameStart + i
            let sample = source >= 0 && source < signal.count ? signal[source] : 0
            input[i] = sample
            mean += sample
        }
        mean /= Float(length)
        for i in 0..<length {
            input[i] -= mean
            energy[i + 1] = energy[i] + input[i] * input[i]
        }
        guard energy[length] > floor * floor * Float(length) else { return (nil, nil, false, power) }

        vDSP_DFT_Execute(forward, input, zero, &real, &imaginary)
        for i in input.indices { input[i] = real[i] * real[i] + imaginary[i] * imaginary[i] }
        vDSP_DFT_Execute(inverse, input, zero, &real, &imaginary)
        // Preserve the padded half for the next forward transform.
        input.withUnsafeMutableBufferPointer { buffer in
            for i in length..<buffer.count { buffer[i] = 0 }
        }

        let inverseScale = 1 / Float(Self.transformLength)
        let totalEnergy = energy[length]
        var cumulative: Float = 0
        for lag in 1...maximumLag + 1 {
            let difference = max(0, energy[length - lag] + totalEnergy - energy[lag] - 2 * real[lag] * inverseScale)
            let perSample = difference / Float(length - lag)
            cumulative += perSample
            normalized[lag] = cumulative > 0 ? perSample * Float(lag) / cumulative : 1
        }

        for lag in minimumLag...maximumLag where isTrough(lag) && normalized[lag] < 0.16 {
            var selected = lag
            // If the first trough is marginal but the double period is much clearer,
            // the prominent second harmonic may have produced an octave error.
            if normalized[lag] > 0.045, lag * 2 + 2 <= maximumLag {
                for alternative in (lag * 2 - 2)...(lag * 2 + 2)
                    where isTrough(alternative) && normalized[alternative] < normalized[selected] * 0.42 {
                    selected = alternative
                }
            }
            let left = normalized[selected - 1], center = normalized[selected], right = normalized[selected + 1]
            let correction = 0.5 * (left - right) / (left - 2 * center + right)
            let frequency = Double(rate) / (Double(selected) + Double(correction))
            let pitch = 69 + 12 * log2(frequency / 440)
            guard pitch.isFinite else { continue }
            let midi = Int(pitch.rounded())
            if (lowMIDI...highMIDI).contains(midi) { return (midi, pitch, true, power) }
        }
        return (nil, nil, true, power)
    }

    private func isTrough(_ lag: Int) -> Bool {
        normalized[lag] < normalized[lag - 1] && normalized[lag] <= normalized[lag + 1]
    }
}
