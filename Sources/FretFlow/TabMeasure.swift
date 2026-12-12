import FretCore
import SwiftUI

extension TabScore {
    var measureCount: Int {
        let audioEnd = Int(ceil((duration - offset) / tickSeconds))
        let end = max(audioEnd, notes.map { $0.tick + $0.length }.max() ?? 0, 1)
        return (end + ticksPerBar - 1) / ticksPerBar
    }

    var measuresPerSystem: Int {
        if beatsPerBar <= 3 { return 4 }
        return beatsPerBar <= 5 ? 3 : 2
    }
}

struct TabMeasure: View {
    let bar: Int
    let beatsPerBar: Int
    let instrument: TabInstrument
    let notes: [TabScoreNote]
    let carriedNotes: [TabScoreNote]
    let scale: CGFloat
    var playPosition: Double? = nil
    var selected: UUID? = nil
    var printing = false
    var systemStart = false

    private var ticksPerBar: Int { beatsPerBar * TabScore.ticksPerBeat }
    private var firstTick: Int { bar * ticksPerBar }
    private let ink = Color(white: 0.08)
    private let muted = Color(white: 0.30)
    private let grid = Color(white: 0.20)
    private let accent = Color(hex: 0x256345)
    private let paper = Color.white
    var left: CGFloat { systemStart ? (bar == 0 ? 31 : 23) : 0 }

    static func height(strings: Int, scale: CGFloat) -> CGFloat {
        (114 + CGFloat(6 * strings)) * scale
    }

    func spacing(in width: CGFloat) -> CGFloat {
        (width - left - 2) / CGFloat(ticksPerBar)
    }

    var body: some View {
        Canvas { context, size in
            var context = context
            context.scaleBy(x: scale, y: scale)
            draw(context, width: size.width / scale)
        }
        .frame(height: Self.height(strings: instrument.openNotes.count, scale: scale))
    }

    private func draw(_ ctx: GraphicsContext, width: CGFloat) {
        let spacing = spacing(in: width)
        let staffBottom: CGFloat = 64
        let tabTop: CGFloat = 98
        let stringCount = instrument.openNotes.count
        let tabBottom = tabTop + CGFloat(stringCount - 1) * 7
        let middleStep = instrument == .bass ? 18 : 30

        func column(_ tick: Int) -> CGFloat { left + (CGFloat(tick - firstTick) + 0.53) * spacing }
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
                  _ color: Color, width: CGFloat = 0.7) {
            var path = Path()
            path.move(to: CGPoint(x: x1, y: y1))
            path.addLine(to: CGPoint(x: x2, y: y2))
            ctx.stroke(path, with: .color(color), lineWidth: width)
        }
        func text(_ value: String, _ x: CGFloat, _ y: CGFloat, font: CGFloat = 8.5,
                  color: Color, serif: Bool = false) {
            ctx.draw(Text(value).font(.system(size: font, weight: .medium, design: serif ? .serif : .monospaced))
                .foregroundStyle(color), at: CGPoint(x: x, y: y))
        }
        func pitch(_ open: Int, _ fret: Int) -> (step: Int, sharp: Bool) {
            // 기타·베이스는 실제 소리보다 한 옥타브 위에 기보한다.
            let midi = open + fret + 12
            let natural = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
            let pc = midi % 12
            return ((midi / 12 - 1) * 7 + natural[pc] - middleStep, [1, 3, 6, 8, 10].contains(pc))
        }

        if let playPosition {
            let tick = max(0, min(Double(ticksPerBar), playPosition - Double(firstTick)))
            let position = left + min(CGFloat(ticksPerBar) - 0.1, CGFloat(tick) + 0.5) * spacing
            ctx.fill(Path(CGRect(x: position, y: 16, width: max(1, spacing * 0.14), height: tabBottom - 11)),
                     with: .color(accent.opacity(0.22)))
        }

        for string in 0..<stringCount {
            let y = tabTop + CGFloat(string) * 7
            line(0, y, width, y, grid)
        }
        for staffLine in 0..<5 {
            let y = staffBottom - CGFloat(staffLine) * 6
            line(0, y, width, y, grid)
        }
        line(width - 0.4, staffBottom - 24, width - 0.4, staffBottom, grid, width: 0.85)
        line(width - 0.4, tabTop, width - 0.4, tabBottom, grid, width: 0.85)
        if systemStart {
            line(0.55, staffBottom - 24, 0.55, tabBottom, grid)
            text(String(bar + 1), 5, 14, font: 8, color: muted, serif: true)
            drawClef(ctx, at: 9, y: staffBottom - 15)
            for (index, letter) in ["T", "A", "B"].enumerated() {
                ctx.fill(Path(CGRect(x: 3, y: tabTop + CGFloat(index) * 7 - 4, width: 8, height: 8)),
                         with: .color(paper))
                text(letter, 7, tabTop + CGFloat(index) * 7, font: 7.7, color: ink)
            }
            if bar == 0 {
                text(String(beatsPerBar), 22, staffBottom - 17, font: 12, color: ink, serif: true)
                text("4", 22, staffBottom - 6, font: 12, color: ink, serif: true)
            }
        }

        let onsets = Dictionary(grouping: notes, by: \.tick)
        let ordered = onsets.keys.sorted()
        let events = ordered.compactMap { tick in
            onsets[tick]?.first(where: { $0.id == selected }) ?? onsets[tick]?.first
        }
        var stems = [(x: CGFloat, top: CGFloat, bottom: CGFloat, flags: Int, tick: Int, length: Int, color: Color)]()
        var previousPitch = [Int: (x: CGFloat, fret: Int)]()
        var previousTick = -8
        var sharpenedSteps = Set<Int>()
        for (index, note) in events.enumerated() {
            let x = column(note.tick)
            let lit = playPosition.map { $0 >= Double(note.tick) && $0 < Double(note.tick + note.length) } ?? false
            let color = lit || onsets[note.tick, default: []].contains { $0.id == selected } ? accent : ink
            if let chord = note.chord, index == 0 || chord != events[index-1].chord || note.tick - previousTick > 4 {
                text(chord, max(x, left + 5), 9, font: 8.5, color: color, serif: true)
            }
            if note.palmMute == true && (index == 0 || events[index-1].palmMute != true || note.tick - previousTick > 4) {
                text("P.M.", max(x, left + 6), 18, font: 6.5, color: muted, serif: true)
            }
            let peers = onsets[note.tick, default: []]
            var lowest = -CGFloat.infinity
            var highest = CGFloat.infinity
            var lowestTab: CGFloat = tabTop
            var positions = [Int: (x: CGFloat, fret: Int)]()
            for string in 0..<stringCount {
                guard let fret = note.frets[string] ?? peers.lazy.compactMap({ $0.frets[string] }).first else { continue }
                let row = tabTop + CGFloat(stringCount - 1 - string) * 7
                lowestTab = max(lowestTab, row)
                let boxWidth = min(spacing * 0.90, fret >= 10 ? 10 : 6.5)
                if note.slide, note.tick - previousTick <= 4, let prior = previousPitch[string] {
                    let rising = prior.fret <= fret
                    line(prior.x + boxWidth * 0.48, row + (rising ? 3.5 : -3.5), x - boxWidth * 0.48,
                         row + (rising ? -3.5 : 3.5), color, width: 0.85)
                }
                ctx.fill(Path(CGRect(x: x - boxWidth / 2, y: row - 4, width: boxWidth, height: 8)),
                         with: .color(lit ? accent : paper))
                text(String(fret), x, row, font: min(8.2, max(6.3, spacing * 0.83)), color: lit ? paper : color)
                positions[string] = (x, fret)

                let position = pitch(instrument.openNotes[string], fret)
                // 개방현 저음도 제 음높이에 그린다. 아주 높은 음만 옥타브 표시로 줄인다.
                let outside = position.step > 14
                let staffStep = outside ? position.step - 7 : position.step
                let headY = staffBottom - CGFloat(staffStep) * 3
                if outside { text("8", x + 5, headY - 4, font: 6, color: muted) }
                if staffStep < -1 {
                    for step in stride(from: -2, through: staffStep, by: -2) {
                        let y = staffBottom - CGFloat(step) * 3
                        line(x - 5, y, x + 5, y, grid)
                    }
                } else if staffStep > 9 {
                    for step in stride(from: 10, through: staffStep, by: 2) {
                        let y = staffBottom - CGFloat(step) * 3
                        line(x - 5, y, x + 5, y, grid)
                    }
                }
                if position.sharp {
                    if sharpenedSteps.insert(position.step).inserted { text("♯", x - 6.5, headY, font: 8, color: color) }
                } else if sharpenedSteps.remove(position.step) != nil {
                    text("♮", x - 6.5, headY, font: 8, color: color)
                }
                let head = Path(ellipseIn: CGRect(x: x - 2.7, y: headY - 1.8, width: 5.5, height: 3.6))
                if note.length >= 8 { ctx.stroke(head, with: .color(color), lineWidth: 0.9) }
                else { ctx.fill(head, with: .color(color)) }
                if [3, 6, 12].contains(note.length) { text("·", x + 5, headY, font: 8, color: color) }
                lowest = max(lowest, headY)
                highest = min(highest, headY)
            }
            previousPitch = positions
            previousTick = note.tick
            if note.length < 16 {
                let stemTop = max(7.0, highest - 13)
                let flags = note.length == 1 ? 2 : (note.length <= 3 ? 1 : 0)
                stems.append((x + 2.2, stemTop, lowest - 0.5, flags, note.tick, note.length, color))
                line(x, lowestTab + 3.8, x, tabBottom + 10, color)
            }
        }

        let beatHeights = Dictionary(grouping: stems.filter { $0.flags > 0 }) { $0.tick / TabScore.ticksPerBeat }
            .mapValues { $0.map(\.top).min() ?? 7 }
        for (index, stem) in stems.enumerated() {
            let beat = stem.tick / TabScore.ticksPerBeat
            let y = stem.flags > 0 ? beatHeights[beat, default: stem.top] : stem.top
            line(stem.x, stem.bottom, stem.x, y, stem.color)
            guard stem.flags > 0 else { continue }
            let next = index + 1 < stems.count ? stems[index + 1] : nil
            let prior = index > 0 ? stems[index - 1] : nil
            let joinsNext = next.map { $0.flags > 0 && $0.tick / TabScore.ticksPerBeat == beat
                && $0.tick - stem.tick <= min(2, stem.length) } ?? false
            let joinsPrior = prior.map { $0.flags > 0 && $0.tick / TabScore.ticksPerBeat == beat
                && stem.tick - $0.tick <= min(2, $0.length) } ?? false
            if let next, joinsNext {
                for flag in 0..<min(stem.flags, next.flags) {
                    let shift = CGFloat(flag) * 2.5
                    line(stem.x, y + shift, next.x, y + shift, ink, width: 1.5)
                    line(stem.x - 2.2, tabBottom + 10 - shift, next.x - 2.2, tabBottom + 10 - shift, ink, width: 1.6)
                }
            }
            let linked = max(joinsNext ? next?.flags ?? 0 : 0, joinsPrior ? prior?.flags ?? 0 : 0)
            if linked < stem.flags {
                for flag in linked..<stem.flags {
                    let curve = y + CGFloat(flag) * 2.5
                    line(stem.x, curve, stem.x + min(4, spacing * 0.7), curve + 4, ink, width: 1.1)
                    line(stem.x - 2.2, tabBottom + 10 - CGFloat(flag) * 2.5, stem.x + 1.5,
                         tabBottom + 8 - CGFloat(flag) * 2.5, ink, width: 1.1)
                }
            }
        }

        var rests = [Bool](repeating: true, count: ticksPerBar)
        for note in (carriedNotes + notes) where note.tick + note.length > firstTick {
            for tick in max(firstTick, note.tick)..<min(firstTick + ticksPerBar, note.tick + note.length) {
                rests[tick - firstTick] = false
            }
        }
        if rests.allSatisfy({ $0 }) {
            drawRest(ctx, length: 16, x: (left + width) * 0.5, y: staffBottom - 12)
            return
        }
        var tick = 0
        while tick < rests.count {
            guard rests[tick] else { tick += 1; continue }
            let gap = rests[tick...].prefix(while: { $0 }).count
            let length = [16, 8, 4, 2, 1].first { $0 <= gap && tick % $0 == 0 } ?? 1
            drawRest(ctx, length: length, x: column(firstTick + tick), y: staffBottom - 12)
            tick += length
        }
    }

    private func drawClef(_ ctx: GraphicsContext, at x: CGFloat, y: CGFloat) {
        var shape = Path()
        if instrument == .bass {
            shape.move(to: CGPoint(x: x + 3, y: y - 4))
            shape.addQuadCurve(to: CGPoint(x: x + 2, y: y + 9), control: CGPoint(x: x + 11, y: y + 1))
            shape.addQuadCurve(to: CGPoint(x: x - 4, y: y - 4), control: CGPoint(x: x + 17, y: y - 15))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 4.8, y: y - 6.7, width: 5.2, height: 5.2)), with: .color(ink))
            for offset in [-4.0, 2.0] {
                ctx.fill(Path(ellipseIn: CGRect(x: x + 7.7, y: y + offset, width: 1.8, height: 1.8)), with: .color(ink))
            }
        } else {
            shape.move(to: CGPoint(x: x + 1, y: y + 14))
            shape.addCurve(to: CGPoint(x: x + 5, y: y - 17), control1: CGPoint(x: x + 11, y: y + 22),
                           control2: CGPoint(x: x - 5, y: y - 5))
            shape.addCurve(to: CGPoint(x: x - 2, y: y + 5), control1: CGPoint(x: x + 11, y: y - 8),
                           control2: CGPoint(x: x - 10, y: y - 2))
            shape.addCurve(to: CGPoint(x: x + 2, y: y - 1), control1: CGPoint(x: x + 9, y: y + 15),
                           control2: CGPoint(x: x + 10, y: y - 9))
        }
        ctx.stroke(shape, with: .color(ink), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
    }

    private func drawRest(_ ctx: GraphicsContext, length: Int, x: CGFloat, y: CGFloat) {
        var mark = Path()
        switch length {
        case 8, 16:
            mark.addRect(CGRect(x: x - 3.5, y: length == 16 ? y - 5 : y - 1, width: 7, height: 2.5))
            ctx.fill(mark, with: .color(muted))
        case 4:
            mark.move(to: CGPoint(x: x - 0.8, y: y - 5))
            mark.addLine(to: CGPoint(x: x + 2.0, y: y - 1.5))
            mark.addLine(to: CGPoint(x: x - 0.9, y: y + 1.1))
            mark.addLine(to: CGPoint(x: x + 1.5, y: y + 3.8))
            mark.addQuadCurve(to: CGPoint(x: x + 0.5, y: y + 6), control: CGPoint(x: x - 3.5, y: y + 2.1))
            ctx.stroke(mark, with: .color(muted), style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round))
        default:
            mark.move(to: CGPoint(x: x + 2.5, y: y - 4))
            mark.addLine(to: CGPoint(x: x - 1, y: y + 5))
            ctx.stroke(mark, with: .color(muted), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
            for flag in 0..<(length == 1 ? 2 : 1) {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 2 - CGFloat(flag), y: y - 3 + CGFloat(flag) * 3,
                                                width: 3.7, height: 2.1)), with: .color(muted))
            }
        }
    }
}
