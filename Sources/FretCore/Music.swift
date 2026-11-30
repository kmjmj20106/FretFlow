import Foundation

public enum ChordQuality: String, CaseIterable, Identifiable, Sendable {
    case major = "", minor = "m", dominant7 = "7", major7 = "maj7", minor7 = "m7", sus2, sus4, add9
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .major: return "major"
        case .minor: return "minor"
        case .dominant7: return "dominant 7"
        case .major7: return "major 7"
        case .minor7: return "minor 7"
        case .sus2: return "suspended 2"
        case .sus4: return "suspended 4"
        case .add9: return "add 9"
        }
    }
    public var label: String { self == .major ? "메이저" : self == .minor ? "마이너" : self == .dominant7 ? "7th" : rawValue }
    public var intervals: [Int] {
        switch self {
        case .major: return [0,4,7]
        case .minor: return [0,3,7]
        case .dominant7: return [0,4,7,10]
        case .major7: return [0,4,7,11]
        case .minor7: return [0,3,7,10]
        case .sus2: return [0,2,7]
        case .sus4: return [0,5,7]
        case .add9: return [0,2,4,7]
        }
    }
    public var isSeventh: Bool { [.dominant7, .major7, .minor7].contains(self) }
    public var isMinor: Bool { self == .minor || self == .minor7 }
}

public struct Barre: Equatable, Sendable {
    public let fret: Int
    public let fromString: Int
    public let toString: Int
    public let finger: Int
}

public struct GuitarChord: Identifiable, Equatable, Sendable {
    public let root: Int
    public let quality: ChordQuality
    /// Six-string arrays run from low E to high e. -1 = muted, 0 = open.
    public let frets: [Int]
    public let fingers: [Int]
    public var id: String { ChordLibrary.rootNames[root] + quality.rawValue }
    public var title: String { ChordLibrary.rootNames[root] + " " + quality.title }
    public var pitchClasses: [Int] { quality.intervals.map { (root + $0) % 12 } }
    public var notes: [String] { pitchClasses.map { ChordLibrary.pitchNames[$0] } }
    public var isMinor: Bool { quality.isMinor }
    public var triadID: String { ChordLibrary.rootNames[root] + (isMinor ? "m" : "") }
    public var fingering: String { frets.map { $0 < 0 ? "×" : String($0) }.joined(separator: " ") }
    public var midiNotes: [Int] { zip(GuitarString.standard, frets).compactMap { $1 < 0 ? nil : $0.midi + $1 } }
    public var tab: String {
        zip(GuitarString.standard, frets).reversed().map { string, fret in
            let name = string.number == 1 ? "e" : String(string.name.prefix(1))
            let mark = fret < 0 ? "x" : String(fret)
            let padding = mark.count == 1 ? "-" : ""
            return "\(name)|--\(mark)\(padding)--"
        }.joined(separator: "\n")
    }
    public func transposed(by semitones: Int) -> GuitarChord {
        ChordLibrary.chord(root: root + semitones % 12, quality: quality)
    }
    public var firstFret: Int { (frets.max() ?? 0) <= 4 ? 1 : (frets.filter { $0 > 0 }.min() ?? 1) }
    public var visibleFrets: Int { max(4, (frets.max() ?? 0) - firstFret + 1) }
    public var barres: [Barre] {
        (1...4).compactMap { finger in
            let strings = (0..<6).filter { fingers[$0] == finger && frets[$0] > 0 }
            guard strings.count > 1, let first = strings.first, let last = strings.last,
                  Set(strings.map { frets[$0] }).count == 1 else { return nil }
            return Barre(fret: frets[first], fromString: first, toString: last, finger: finger)
        }
    }
    public var barre: Bool { !barres.isEmpty }
    public var isEasy: Bool { !barre && (frets.max() ?? 0) <= 4 }
    public var positionLabel: String { barre ? "BARRE" : frets.contains(0) ? "OPEN CHORD" : "MOVABLE" }
}

public enum ChordLibrary {
    public static let rootNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    public static let pitchNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    private static let rootAliases = [["C", "B#"], ["C#", "Db"], ["D"], ["D#", "Eb"], ["E", "Fb"], ["F", "E#"], ["F#", "Gb"], ["G"], ["G#", "Ab"], ["A"], ["A#", "Bb"], ["B", "Cb"]]

    // Preserve the original ten fingerings; use familiar open shapes when possible.
    private static let openShapes: [String: (frets: [Int], fingers: [Int])] = [
        "C": ([-1,3,2,0,1,0], [0,3,2,0,1,0]), "D": ([-1,-1,0,2,3,2], [0,0,0,1,3,2]),
        "E": ([0,2,2,1,0,0], [0,2,3,1,0,0]), "F": ([1,3,3,2,1,1], [1,3,4,2,1,1]),
        "G": ([3,2,0,0,0,3], [2,1,0,0,0,3]), "A": ([-1,0,2,2,2,0], [0,0,1,2,3,0]),
        "Am": ([-1,0,2,2,1,0], [0,0,2,3,1,0]), "Dm": ([-1,-1,0,2,3,1], [0,0,0,2,3,1]),
        "Em": ([0,2,2,0,0,0], [0,2,3,0,0,0]), "Bm": ([-1,2,4,4,3,2], [0,1,3,4,2,1]),
        "C7": ([-1,3,2,3,1,0], [0,3,2,4,1,0]), "D7": ([-1,-1,0,2,1,2], [0,0,0,2,1,3]),
        "E7": ([0,2,0,1,0,0], [0,2,0,1,0,0]), "G7": ([3,2,0,0,0,1], [3,2,0,0,0,1]),
        "A7": ([-1,0,2,0,2,0], [0,0,1,0,2,0]), "B7": ([-1,2,1,2,0,2], [0,2,1,3,0,4]),
        "Cmaj7": ([-1,3,2,0,0,0], [0,3,2,0,0,0]), "Dmaj7": ([-1,-1,0,2,2,2], [0,0,0,1,2,3]),
        "Emaj7": ([0,2,1,1,0,0], [0,3,1,2,0,0]), "Fmaj7": ([-1,-1,3,2,1,0], [0,0,3,2,1,0]),
        "Gmaj7": ([3,2,0,0,0,2], [3,2,0,0,0,1]), "Amaj7": ([-1,0,2,1,2,0], [0,0,2,1,3,0]),
        "Dm7": ([-1,-1,0,2,1,1], [0,0,0,2,1,1]), "Em7": ([0,2,0,0,0,0], [0,2,0,0,0,0]),
        "Am7": ([-1,0,2,0,1,0], [0,0,2,0,1,0]),
        "Csus2": ([-1,3,0,0,3,3], [0,1,0,0,2,3]), "Dsus2": ([-1,-1,0,2,3,0], [0,0,0,1,3,0]),
        "Esus2": ([0,2,4,4,0,0], [0,1,3,4,0,0]), "Gsus2": ([3,0,0,0,3,3], [2,0,0,0,3,4]),
        "Asus2": ([-1,0,2,2,0,0], [0,0,1,2,0,0]), "Csus4": ([-1,3,3,0,1,1], [0,3,4,0,1,1]),
        "Dsus4": ([-1,-1,0,2,3,3], [0,0,0,1,2,3]), "Esus4": ([0,2,2,2,0,0], [0,1,2,3,0,0]),
        "Gsus4": ([3,3,0,0,1,3], [2,3,0,0,1,4]), "Asus4": ([-1,0,2,2,3,0], [0,0,1,2,3,0]),
        "Cadd9": ([-1,3,2,0,3,3], [0,2,1,0,3,4]), "Dadd9": ([-1,5,4,2,3,0], [0,4,3,1,2,0]),
        "Eadd9": ([0,2,4,1,0,0], [0,2,4,1,0,0]), "Fadd9": ([1,-1,3,2,1,3], [1,0,3,2,1,4]),
        "Gadd9": ([3,2,0,2,0,3], [2,1,0,3,0,4]), "Aadd9": ([-1,0,2,4,2,0], [0,0,1,3,2,0])
    ]

    private static func movable(root: Int, quality: ChordQuality, fromA: Bool) -> GuitarChord {
        let base = (root - (fromA ? 9 : 4) + 12) % 12
        let frets: [Int], fingers: [Int]
        switch (fromA, quality) {
        case (false, .major): frets = [0,2,2,1,0,0]; fingers = [1,3,4,2,1,1]
        case (false, .minor): frets = [0,2,2,0,0,0]; fingers = [1,3,4,1,1,1]
        case (false, .dominant7): frets = [0,2,0,1,0,0]; fingers = [1,3,1,2,1,1]
        case (false, .major7): frets = [0,2,1,1,0,0]; fingers = [1,4,2,3,1,1]
        case (false, .minor7): frets = [0,2,0,0,0,0]; fingers = [1,3,1,1,1,1]
        case (false, .sus2): frets = [0,2,4,4,0,0]; fingers = [1,2,3,4,1,1]
        case (false, .sus4): frets = [0,2,2,2,0,0]; fingers = [1,2,3,4,1,1]
        case (false, .add9): frets = [0,2,4,1,0,0]; fingers = [1,3,4,2,1,1]
        case (true, .major): frets = [-1,0,2,2,2,0]; fingers = [0,1,2,3,4,1]
        case (true, .minor): frets = [-1,0,2,2,1,0]; fingers = [0,1,3,4,2,1]
        case (true, .dominant7): frets = [-1,0,2,0,2,0]; fingers = [0,1,3,1,4,1]
        case (true, .major7): frets = [-1,0,2,1,2,0]; fingers = [0,1,3,2,4,1]
        case (true, .minor7): frets = [-1,0,2,0,1,0]; fingers = [0,1,3,1,2,1]
        case (true, .sus2): frets = [-1,0,2,2,0,0]; fingers = [0,1,3,4,1,1]
        case (true, .sus4): frets = [-1,0,2,2,3,0]; fingers = [0,1,2,3,4,1]
        case (true, .add9): frets = [-1,0,2,4,2,0]; fingers = [0,1,2,4,3,1]
        }
        let moved = frets.map { $0 < 0 ? -1 : $0 + base }
        return GuitarChord(root: root, quality: quality, frets: moved, fingers: zip(moved, fingers).map { $0 <= 0 ? 0 : $1 })
    }

    public static let all: [GuitarChord] = (0..<12).flatMap { root in
        ChordQuality.allCases.map { quality -> GuitarChord in
            let id = rootNames[root] + quality.rawValue
            if let shape = openShapes[id] { return GuitarChord(root: root, quality: quality, frets: shape.frets, fingers: shape.fingers) }
            let e = movable(root: root, quality: quality, fromA: false)
            let a = movable(root: root, quality: quality, fromA: true)
            let eCost = (e.frets.max() ?? 0) + 2 * (e.visibleFrets - 4)
            let aCost = (a.frets.max() ?? 0) + 2 * (a.visibleFrets - 4)
            return aCost < eCost ? a : e
        }
    }

    public static func chord(root: Int, quality: ChordQuality) -> GuitarChord {
        all[((root % 12 + 12) % 12) * ChordQuality.allCases.count + ChordQuality.allCases.firstIndex(of: quality)!]
    }
    public static func aliases(for chord: GuitarChord) -> [String] { rootAliases[chord.root].map { $0 + chord.quality.rawValue } }
    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b").replacingOccurrences(of: " ", with: "").lowercased()
    }
    private static let index: [String: GuitarChord] = {
        var result = [String: GuitarChord]()
        for chord in all { for alias in aliases(for: chord) { result[normalized(alias)] = chord } }
        return result
    }()
    public static func chord(_ id: String) -> GuitarChord? { index[normalized(id)] }
    public static func search(_ query: String, quality: ChordQuality? = nil) -> [GuitarChord] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.filter { chord in
            guard quality == nil || chord.quality == quality else { return false }
            return query.isEmpty || aliases(for: chord).contains { normalized($0).contains(normalized(query)) }
                || chord.title.localizedCaseInsensitiveContains(query) || chord.quality.label.contains(query)
        }
    }
}

public struct MusicalKey: Hashable, Identifiable, Sendable, CaseIterable {
    public let root: Int
    public let minor: Bool
    public var rawValue: String { ChordLibrary.rootNames[root] + (minor ? " minor" : " major") }
    public var id: String { rawValue }
    public static let allCases = (0..<12).flatMap { root in [MusicalKey(root: root, minor: false), MusicalKey(root: root, minor: true)] }
    public static let c = MusicalKey(root: 0, minor: false)
    public static let g = MusicalKey(root: 7, minor: false)
    public static let am = MusicalKey(root: 9, minor: true)
    public var tonic: String { ChordLibrary.chord(root: root, quality: minor ? .minor : .major).id }
    public var scale: Set<Int> { Set((minor ? [0,2,3,5,7,8,10] : [0,2,4,5,7,9,11]).map { (root + $0) % 12 }) }
    public var chords: [String] {
        ChordLibrary.all.filter {
            Set($0.pitchClasses).isSubset(of: scale) ||
            (minor && $0.root == (root + 7) % 12 && [.major, .dominant7].contains($0.quality))
        }.map(\.id)
    }
}

public enum RecommendationRole: String, CaseIterable, Sendable {
    case smooth = "자연스럽게 이어가기", color = "색채 더하기", explore = "의외의 전개"
}

public struct KeyHypothesis: Sendable {
    public let key: MusicalKey
    /// Relative heuristic weight, not a calibrated key-detection probability.
    public let weight: Double
}

public struct Recommendation: Identifiable, Sendable {
    public let chord: GuitarChord
    public let reason: String
    public let role: RecommendationRole
    public var tag: String { role.rawValue }
    public var id: String { chord.id }
}

public enum Harmony {
    /// Keep multiple possible tonal centers; one chord never fixes a key.
    public static func inferKeys(history: [String]) -> [KeyHypothesis] {
        let recent = Array(history.suffix(8)).compactMap(ChordLibrary.chord)
        guard !recent.isEmpty else { return [] }
        let scored = MusicalKey.allCases.map { key -> (MusicalKey, Double) in
            var total = 0.0, weightSum = 0.0
            for (index, chord) in recent.enumerated() {
                let weight = pow(0.84, Double(recent.count - index - 1))
                let inside = Double(Set(chord.pitchClasses).intersection(key.scale).count) / Double(chord.pitchClasses.count)
                let tonic = chord.id == key.tonic ? 0.18 : 0
                let dominant = chord.root == (key.root + 7) % 12 && chord.quality == .dominant7 ? 0.13 : 0
                total += weight * (inside + tonic + dominant); weightSum += weight
            }
            return (key, total / weightSum)
        }
        // A soft mixture deliberately retains relative-major/minor ambiguity.
        let maximum = scored.map(\.1).max() ?? 0
        let weights = scored.map { exp(($0.1 - maximum) * 7) }
        let sum = weights.reduce(0, +)
        return zip(scored, weights).map { KeyHypothesis(key: $0.0.0, weight: $0.1 / sum) }
            .sorted { $0.weight == $1.weight ? $0.key.rawValue < $1.key.rawValue : $0.weight > $1.weight }
    }

    /// Symmetric nearest pitch-class movement in semitones; octave/register independent.
    public static func pitchMotion(from: GuitarChord, to: GuitarChord) -> Double {
        func nearest(_ a: [Int], _ b: [Int]) -> Double {
            a.reduce(0.0) { sum, pitch in
                sum + Double(b.map { min(abs(pitch - $0), 12 - abs(pitch - $0)) }.min() ?? 6)
            } / Double(a.count)
        }
        return (nearest(from.pitchClasses, to.pitchClasses) + nearest(to.pitchClasses, from.pitchClasses)) / 2
    }

    /// Movement of the displayed standard fingering, not an estimate of the user's actual hand.
    public static func handMotion(from: GuitarChord, to: GuitarChord) -> Double {
        let changes = zip(from.frets, to.frets).map { a, b -> Double in
            if a < 0 || b < 0 { return a == b ? 0 : 1.5 }
            return Double(min(7, abs(a - b)))
        }
        return changes.reduce(0, +) / 6
    }

    public static func recommend(
        after current: String, key: MusicalKey? = nil, history: [String], easyOnly: Bool, capoFret: Int = 0
    ) -> [Recommendation] {
        guard let previous = ChordLibrary.chord(current) else { return [] }
        var context = history
        if context.last != previous.id { context.append(previous.id) }
        let hypotheses = key.map { [KeyHypothesis(key: $0, weight: 1)] } ?? inferKeys(history: context)
        let allowed = key.map { Set($0.chords) }
        let previousShape = previous.transposed(by: -capoFret)
        let candidates = ChordLibrary.all.filter {
            $0.id != previous.id && (!easyOnly || $0.transposed(by: -capoFret).isEasy) && (allowed == nil || allowed!.contains($0.id))
        }
        struct Features {
            let chord: GuitarChord
            let common: [Int]
            let motion: Double
            let hand: Double
            let fit: Double
            let cadence: Double
            let repetition: Double
        }
        let features = candidates.map { chord -> Features in
            let common = Array(Set(previous.pitchClasses).intersection(chord.pitchClasses)).sorted()
            let fit = hypotheses.reduce(0.0) { sum, h in
                sum + h.weight * Double(Set(chord.pitchClasses).intersection(h.key.scale).count) / Double(chord.pitchClasses.count)
            }
            var cadence = 0.0
            if previous.quality == .dominant7 && chord.root == (previous.root + 5) % 12 { cadence += 2.0 }
            if previous.quality == .minor7 && chord.quality == .dominant7 && chord.root == (previous.root + 5) % 12 { cadence += 1.8 }
            if [.sus2, .sus4].contains(previous.quality), chord.root == previous.root, [.major, .minor].contains(chord.quality) { cadence += 2.5 }
            cadence += hypotheses.reduce(0) { $0 + ($1.key.tonic == chord.triadID ? $1.weight * 0.8 : 0) }
            let repetition = context.suffix(8).reversed().enumerated().reduce(0.0) { sum, entry in
                sum + (entry.element == chord.id ? pow(0.82, Double(entry.offset)) * 0.75 : 0)
            }
            return Features(chord: chord, common: common, motion: pitchMotion(from: previous, to: chord),
                            hand: handMotion(from: previousShape, to: chord.transposed(by: -capoFret)),
                            fit: fit, cadence: cadence, repetition: repetition)
        }
        func score(_ f: Features, role: RecommendationRole) -> Double {
            let common = Double(f.common.count) / Double(max(previous.pitchClasses.count, f.chord.pitchClasses.count))
            let near = max(0, 1 - f.motion / 3)
            let ease = max(0, 1 - f.hand / 5)
            let sameRoot = f.chord.root == previous.root
            let extended = f.chord.quality.isSeventh || f.chord.quality == .add9
            let base = ease * 0.4 - f.repetition
            switch role {
            case .smooth:
                return base + near * 1.4 + common + f.fit * 1.7 + f.cadence
                    - (sameRoot ? 0.8 : 0) - (extended && !previous.quality.isSeventh ? 0.4 : 0)
                    - ([.sus2, .sus4].contains(f.chord.quality) ? 0.7 : 0)
            case .color:
                return base + near * 1.5 + common * 1.3 + f.fit * 0.4
                    + (sameRoot ? 1.0 : 0) + (extended ? 0.6 : 0)
            case .explore:
                let changedQuality = f.chord.isMinor != previous.isMinor
                return base + near * 1.3 + common * 0.8 + (1 - f.fit) * 2.5
                    + (changedQuality ? 0.3 : 0) - (sameRoot ? 0.5 : 0)
            }
        }
        var chosen = [Recommendation]()
        for role in RecommendationRole.allCases {
            var pool = features.filter { f in
                !chosen.contains { $0.id == f.chord.id || Set($0.chord.pitchClasses) == Set(f.chord.pitchClasses) }
            }
            // Exploration still has a musical connection: shared notes or short pitch movement.
            if role == .explore {
                let connected = pool.filter { !$0.common.isEmpty && $0.motion <= 2 }
                if !connected.isEmpty { pool = connected }
            }
            guard let best = pool.sorted(by: {
                let a = score($0, role: role), b = score($1, role: role)
                return a == b ? $0.chord.id < $1.chord.id : a > b
            }).first else { continue }
            let shared = best.common.map { ChordLibrary.pitchNames[$0] }.joined(separator: "·")
            let connection = shared.isEmpty ? "가까운 음으로 이동해요." : "\(shared)음을 유지하며 연결해요."
            let reason: String
            switch role {
            case .smooth:
                reason = best.cadence >= 1.8 ? "앞 코드의 긴장을 풀며 이어가요. " + connection : "최근 흐름과 음의 가까운 이동을 참고했어요. " + connection
            case .color:
                reason = best.chord.root == previous.root ? "같은 근음에 \(best.chord.quality.label) 색채를 더해요." : "공통음을 남기고 화음의 색을 바꿔요. " + connection
            case .explore:
                reason = key == nil && best.fit < 0.8 ? "추정 조성 밖의 음으로 분위기를 전환해요. " + connection : "다른 화음으로 전개를 넓혀봐요. " + connection
            }
            chosen.append(Recommendation(chord: best.chord, reason: reason, role: role))
        }
        return chosen
    }
}
