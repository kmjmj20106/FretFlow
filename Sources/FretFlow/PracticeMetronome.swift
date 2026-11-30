import AVFoundation
import SwiftUI
import FretCore

final class PracticeMetronome: ObservableObject {
    @Published private(set) var tempo = 100
    @Published private(set) var audible = true
    @Published private(set) var running = false
    @Published private(set) var error: String?
    private var player: AVAudioPlayer?

    func setTempo(_ bpm: Int) {
        let pattern = MetronomePattern(bpm: bpm)
        guard pattern.bpm != tempo else { return }
        tempo = pattern.bpm
        if running { start() }
    }

    func setAudible(_ audible: Bool) {
        self.audible = audible
        player?.volume = audible ? 1 : 0
    }

    func toggle() { if running { stop() } else { start() } }

    private func start() {
        stop()
        error = nil
        let pattern = MetronomePattern(bpm: tempo)
        let audio = ChordPlayer.waveData(pattern.samples(), rate: MetronomePattern.sampleRate)
        guard let player = try? AVAudioPlayer(data: audio) else {
            error = "메트로놈을 재생할 수 없어요."
            return
        }
        player.numberOfLoops = -1
        player.volume = audible ? 1 : 0
        guard player.play() else {
            error = "메트로놈을 재생할 수 없어요. 오디오 출력을 확인해 주세요."
            return
        }
        self.player = player
        running = true
    }

    func stop() {
        player?.stop()
        player = nil
        running = false
    }

    var beat: Int? {
        guard let player, player.isPlaying else { return nil }
        return MetronomePattern(bpm: tempo).beat(at: player.currentTime)
    }
}

struct MetronomeControls: View {
    @ObservedObject var metronome: PracticeMetronome
    let micActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Label("메트로놈", systemImage: "metronome")
                    .font(.system(size: 13, weight: .semibold))
                let tempo = Binding(get: { metronome.tempo }, set: metronome.setTempo)
                HStack(spacing: 5) {
                    TextField("BPM", value: tempo, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder).frame(width: 45).monospacedDigit()
                        .accessibilityLabel("템포 BPM")
                    Text("BPM")
                    Stepper("템포 조절", value: tempo, in: MetronomePattern.tempos)
                        .labelsHidden()
                }
                .fixedSize().font(.system(size: 12))
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !metronome.running)) { _ in
                    let beat = metronome.beat
                    HStack(spacing: 7) {
                        ForEach(0..<MetronomePattern.beatsPerBar, id: \.self) { index in
                            Circle()
                                .fill(beat == index ? Palette.accent : Palette.line)
                                .frame(width: index == 0 ? 11 : 8, height: index == 0 ? 11 : 8)
                        }
                    }
                    .accessibilityLabel(beat.map { "\($0 + 1)박" } ?? "박자 대기")
                }
                Text("4/4").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                Toggle("클릭 소리", isOn: Binding(get: { metronome.audible }, set: metronome.setAudible))
                    .toggleStyle(.switch).controlSize(.mini).tint(Palette.accent)
                    .font(.system(size: 11))
                Button(metronome.running ? "메트로놈 정지" : "메트로놈 시작") { metronome.toggle() }
                    .buttonStyle(AppButton())
            }
            if let error = metronome.error {
                Text(error).font(.system(size: 11)).foregroundStyle(Palette.orange)
            } else if micActive && metronome.audible {
                Text("클릭 소리가 마이크에 들어가지 않도록 헤드폰을 사용하세요.")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}
