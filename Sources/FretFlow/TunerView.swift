import SwiftUI
import FretCore

struct TunerView: View {
    @ObservedObject var model: AppModel
    @State private var selectedString: GuitarString?

    private var target: GuitarString? {
        selectedString ?? model.tunerFrequency.flatMap(GuitarString.nearest)
    }
    private var cents: Double? {
        guard let target, let frequency = model.tunerFrequency else { return nil }
        return target.cents(from: frequency)
    }
    private var inTune: Bool { cents.map { abs($0) <= 3 } ?? false }
    private var guidance: String {
        if model.requestingPermission { return "마이크 권한을 확인하고 있어요" }
        guard model.isTuning else { return "마이크를 시작하면 음높이를 표시해요" }
        guard let cents else { return "맞출 줄을 한 번 튕겨 주세요" }
        if inTune { return "잘 맞았어요" }
        if selectedString != nil, abs(cents) > 200 { return "선택한 줄을 튕겼는지 확인해 주세요" }
        return cents < 0 ? "음이 낮아요 · 조금 높여 주세요" : "음이 높아요 · 조금 낮춰 주세요"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 9) {
                    Text("기타 튜너").font(.system(size: 32, weight: .semibold, design: .rounded))
                    Text("표준 튜닝  ·  E2  A2  D3  G3  B3  E4  ·  A4 = 440 Hz")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button { model.toggleListening() } label: {
                    Label(model.isTuning ? "마이크 중지" : "마이크 시작", systemImage: model.isTuning ? "stop.fill" : "mic")
                }
                .buttonStyle(AppButton(primary: true))
                .disabled(model.requestingPermission)
                .keyboardShortcut(.space, modifiers: [])
            }

            if let error = model.tunerError {
                HStack {
                    Label(error, systemImage: "exclamationmark.circle")
                    Spacer()
                    Button("마이크 설정") { model.openMicrophoneSettings() }
                        .buttonStyle(.plain).foregroundStyle(Palette.accent)
                }
                .font(.system(size: 12)).padding(14)
                .background(Palette.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            }

            Panel {
                VStack(spacing: 18) {
                    HStack(spacing: 44) {
                        frequencyLabel("현재 음", frequency: model.tunerFrequency)
                        VStack(spacing: 5) {
                            Text(target?.name ?? "—")
                                .font(.system(size: 78, weight: .medium, design: .rounded))
                                .monospacedDigit().foregroundStyle(inTune ? Palette.accent : Palette.text)
                                .accessibilityLabel(target.map { "목표 \($0.number)번 줄 \($0.name)" } ?? "목표 줄 대기")
                            Text(cents.map { String(format: "%+.1f ¢", $0) } ?? "— ¢")
                                .font(.system(size: 15, weight: .medium, design: .monospaced))
                                .foregroundStyle(Palette.muted)
                        }
                        .frame(minWidth: 145)
                        frequencyLabel("목표 음", frequency: target?.frequency)
                    }
                    TuningScale(cents: cents, inTune: inTune).frame(maxWidth: 560)
                    Label(guidance, systemImage: inTune ? "checkmark.circle.fill" : "tuningfork")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(inTune ? Palette.accent : Palette.muted)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("맞출 줄").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    stringButton("자동", detail: "가까운 줄 감지", string: nil)
                    ForEach(GuitarString.standard) { string in
                        stringButton(string.name, detail: "\(string.number)번 줄", string: string)
                    }
                }
                Text("다른 줄을 뮤트하고 개방현을 한 줄씩 튕겨 주세요. 음이 많이 틀어졌다면 줄을 직접 선택하세요.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
    }

    private func frequencyLabel(_ title: String, frequency: Double?) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 11)).foregroundStyle(Palette.muted)
            Text(frequency.map { String(format: "%.2f Hz", $0) } ?? "— Hz")
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .monospacedDigit()
        }.frame(width: 112)
    }

    private func stringButton(_ name: String, detail: String, string: GuitarString?) -> some View {
        let selected = selectedString == string
        let detected = string != nil && target == string
        return Button { selectedString = string } label: {
            VStack(spacing: 5) {
                Text(name).font(.system(size: 17, weight: .semibold, design: .rounded))
                Text(detail).font(.system(size: 10))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 13)
            .foregroundStyle(selected || detected ? Palette.accent : Palette.muted)
            .background(selected ? Palette.accent.opacity(0.12) : Palette.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(
                selected || detected ? Palette.accent.opacity(0.6) : Palette.line
            ))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The scale shows ±50 cents, and the numeric reading retains the full offset.
private struct TuningScale: View {
    let cents: Double?
    let inTune: Bool

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ForEach(0...20, id: \.self) { tick in
                    let center = tick == 10
                    Capsule().fill(center ? Palette.accent : Palette.muted.opacity(0.38))
                        .frame(width: center ? 2 : 1, height: center ? 32 : tick % 5 == 0 ? 21 : 11)
                        .position(x: width * CGFloat(tick) / 20, y: 21)
                }
                if let cents {
                    let position = (min(50, max(-50, cents)) + 50) / 100
                    Capsule().fill(inTune ? Palette.accent : Palette.orange)
                        .frame(width: 5, height: 42)
                        .position(x: width * position, y: 21)
                }
            }
            .frame(height: 42)
            HStack {
                Text("−50 ¢")
                Spacer()
                Text("0")
                Spacer()
                Text("+50 ¢")
            }
            .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 8)
        .accessibilityHidden(true)
    }
}
