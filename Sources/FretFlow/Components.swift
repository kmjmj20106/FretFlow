import SwiftUI
import FretCore

enum Palette {
    static let background = Color(hex: 0x101411)
    static let sidebar = Color(hex: 0x151A16)
    static let panel = Color(hex: 0x1B211C)
    static let raised = Color(hex: 0x252E26)
    static let line = Color(hex: 0x333D33)
    static let text = Color(hex: 0xF0F3E9)
    static let muted = Color(hex: 0x9AA798)
    static let accent = Color(hex: 0xD7F6A4)
    static let orange = Color(hex: 0xE8B680)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

struct Panel<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Palette.line.opacity(0.7), lineWidth: 1))
    }
}

struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.8).foregroundStyle(Palette.muted)
    }
}

struct Chip: View {
    let text: String
    var color: Color = Palette.accent
    var body: some View {
        Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(color.opacity(0.09), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.18), lineWidth: 1))
    }
}

struct AppButton: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 11)
            .foregroundStyle(primary ? Palette.background : Palette.text)
            .background(primary ? Palette.accent : Palette.raised, in: RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct ChordDiagram: View {
    let chord: GuitarChord
    var compact = false
    var body: some View {
        Canvas { context, size in
            let left = 25.0, right = size.width - 25
            let top = 30.0, bottom = size.height - 27
            let stringGap = (right - left) / 5
            let firstFret = chord.firstFret
            let fretGap = (bottom - top) / Double(chord.visibleFrets)
            for fret in 0...chord.visibleFrets {
                var path = Path()
                path.move(to: .init(x: left, y: top + Double(fret) * fretGap))
                path.addLine(to: .init(x: right, y: top + Double(fret) * fretGap))
                let nut = fret == 0 && firstFret == 1
                context.stroke(path, with: .color(nut ? Palette.text.opacity(0.6) : Palette.muted.opacity(0.28)), lineWidth: nut ? 4 : 1)
            }
            for string in 0..<6 {
                let x = left + Double(string) * stringGap
                var path = Path()
                path.move(to: .init(x: x, y: top)); path.addLine(to: .init(x: x, y: bottom))
                context.stroke(path, with: .color(Palette.muted.opacity(0.38)), lineWidth: string < 3 ? 1.4 : 1)
                let label = ["E","A","D","G","B","e"][string]
                context.draw(Text(label).font(.system(size: 10, design: .monospaced)).foregroundColor(Palette.muted), at: .init(x: x, y: bottom + 18))
                let fret = chord.frets[string]
                if fret <= 0 {
                    context.draw(Text(fret == 0 ? "○" : "×").font(.system(size: 15, weight: .medium)).foregroundColor(fret == 0 ? Palette.accent : Palette.muted), at: .init(x: x, y: 13))
                }
            }
            for barre in chord.barres {
                let y = top + (Double(barre.fret - firstFret) + 0.5) * fretGap
                let rect = CGRect(x: left + Double(barre.fromString) * stringGap - 9, y: y - 8, width: Double(barre.toString - barre.fromString) * stringGap + 18, height: 16)
                context.fill(Path(roundedRect: rect, cornerRadius: 9), with: .color(Palette.accent.opacity(0.50)))
            }
            for string in 0..<6 where chord.frets[string] > 0 {
                let x = left + Double(string) * stringGap
                let y = top + (Double(chord.frets[string] - firstFret) + 0.5) * fretGap
                let radius = compact ? 9.0 : 11.0
                context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(Palette.accent))
                context.draw(Text(String(chord.fingers[string])).font(.system(size: compact ? 10 : 12, weight: .bold)).foregroundColor(Palette.background), at: .init(x: x, y: y))
            }
            for row in 0..<chord.visibleFrets {
                context.draw(Text(String(firstFret + row)).font(.system(size: 9, design: .monospaced)).foregroundColor(Palette.muted.opacity(0.65)), at: .init(x: 8, y: top + (Double(row) + 0.5) * fretGap))
            }
        }
        .accessibilityLabel("\(chord.id) 운지, \(chord.firstFret)프렛부터 표시, 낮은 E현부터 \(chord.fingering)")
    }
}

struct WaveformView: View {
    let samples: [Float]
    let active: Bool
    var body: some View {
        Canvas { context, size in
            var baseline = Path()
            baseline.move(to: .init(x: 0, y: size.height / 2)); baseline.addLine(to: .init(x: size.width, y: size.height / 2))
            context.stroke(baseline, with: .color(Palette.line), style: StrokeStyle(lineWidth: 1, dash: [2,4]))
            guard !samples.isEmpty else { return }
            let count = min(100, samples.count)
            let step = size.width / Double(count)
            for index in 0..<count {
                let amplitude = active ? min(1, Double(abs(samples[index])) * 5) : 0
                let height = max(2, amplitude * (size.height - 4))
                let rect = CGRect(x: Double(index) * step, y: (size.height - height) / 2, width: max(1, step - 2), height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Palette.accent.opacity(active ? 0.8 : 0.18)))
            }
        }
        .accessibilityLabel(active ? "오디오 입력 파형" : "오디오 입력 대기")
    }
}

struct ChromaView: View {
    let values: [Double]
    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<12) { index in
                VStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4).fill(Palette.accent.opacity(values[safe: index, default: 0] > 0.45 ? 0.9 : 0.25))
                        .frame(height: max(4, values[safe: index, default: 0] * 65))
                        .frame(height: 65, alignment: .bottom)
                    Text(ChordLibrary.pitchNames[index]).font(.system(size: 8, design: .monospaced)).foregroundStyle(Palette.muted)
                }.frame(maxWidth: .infinity)
            }
        }
    }
}

extension Array {
    subscript(safe index: Int, default fallback: Element) -> Element { indices.contains(index) ? self[index] : fallback }
}
