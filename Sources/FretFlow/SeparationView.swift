import FretCore
import SwiftUI

struct SeparationView: View {
    @ObservedObject var model: SeparationModel
    @State private var youtubeLink = ""
    @State private var scrubbing = false
    @State private var scrubTime = 0.0
    @State private var practicing = false

    var body: some View {
        Group {
            if let id = model.activeTab, let score = model.scores[id],
               let track = model.tracks.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 10) {
                    errorMessage
                    if model.work != nil { progressPanel }
                    RhythmTabView(title: track.title, score: score, practicing: $practicing, playhead: model.playhead,
                                  playing: model.isPlaying, seek: model.seek,
                                  update: { model.updateScore($0, for: id) },
                                  save: { model.exportTab(id) }, savePDF: { model.exportTabPDF(id) },
                                  load: { model.importTab(id) }, close: { practicing = false; model.closeTab() },
                                  saveProject: model.saveProject, regenerate: { model.transcribe(track, regenerate: true) }, transport: transport)
                    .id(id)
                }
                .padding(practicing ? 8 : 18)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("음원 분리").font(.system(size: 26, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("로컬 악보 작업판", action: model.openLocalStudio).buttonStyle(AppButton())
                    }
                    if model.input != nil { transport }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            inputPanel
                            errorMessage
                            if model.work != nil { progressPanel }
                            if !model.tracks.isEmpty { tracksPanel }
                        }
                    }
                }
                .padding(24)
            }
        }
        .background(PlaybackKeys(model: model, input: model.input, track: model.activeTab))
        .onChange(of: model.input) { _, _ in practicing = false }
        .onAppear { model.refreshEngine() }
    }

    @ViewBuilder private var errorMessage: some View {
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.system(size: 12)).foregroundStyle(Palette.orange)
                .textSelection(.enabled)
        }
    }

    private var inputPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "waveform").foregroundStyle(Palette.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.inputTitle ?? "음원 파일").font(.system(size: 14, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Text(model.duration.map { "\(time($0)) · 최대 8분" } ?? "최대 8분 · WAV, MP3, M4A, FLAC")
                            .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    Button(model.input == nil ? "파일 선택" : "파일 바꾸기") { model.chooseFile() }
                        .buttonStyle(AppButton()).disabled(model.work != nil)
                    Button("프로젝트 열기") { model.chooseProject() }
                        .buttonStyle(AppButton()).disabled(model.work != nil)
                    if model.input != nil {
                        Button("프로젝트 저장") { model.saveProject() }
                            .buttonStyle(AppButton()).disabled(model.work != nil)
                    }
                    Button("분리 시작") { model.separate() }
                        .buttonStyle(AppButton(primary: true))
                        .disabled(model.work != nil || model.input == nil || !model.engineReady)
                }
                HStack(spacing: 10) {
                    TextField("YouTube 동영상 링크", text: $youtubeLink)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(importLink)
                    Button("링크에서 가져오기", action: importLink).buttonStyle(AppButton())
                        .disabled(model.work != nil || !model.engineReady || youtubeLink.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                HStack(spacing: 12) {
                    Picker("분리 방식", selection: $model.mode) {
                        ForEach(SeparationModel.Mode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 176).disabled(model.work != nil)
                    Text(model.mode.detail).font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Spacer()
                    if !model.engineReady || model.engineRecoveryAvailable {
                        Button(model.engineReady ? "분리 엔진 복구" : "분리 엔진 설치") { model.installEngine() }
                            .buttonStyle(AppButton()).disabled(model.work != nil)
                    }
                }
                if model.input != nil && model.tracks.isEmpty {
                    HStack(spacing: 10) {
                        Text("이미 분리한 트랙이나 독주 녹음").font(.system(size: 12)).foregroundStyle(Palette.muted)
                        Spacer()
                        Button("원본으로 기타 타브 만들기") { model.transcribeOriginal(as: .guitar) }
                        Button("원본으로 베이스 타브 만들기") { model.transcribeOriginal(as: .bass) }
                    }
                    .buttonStyle(AppButton())
                    .disabled(model.work != nil)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, model.work == nil, let url = urls.first, url.isFileURL else { return false }
            if url.pathExtension.lowercased() == "fretflow" { model.openProject(url) }
            else { model.select(url) }
            return true
        }
    }

    private func importLink() {
        let link = youtubeLink.trimmingCharacters(in: .whitespacesAndNewlines)
        if !link.isEmpty { model.importYouTube(link) }
    }

    private var transport: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                seekButton("backward.end.fill", "처음으로", 0)
                seekButton("gobackward.5", "5초 뒤로 (←)", model.playhead - 5)
                Button {
                    model.togglePlayback()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17)).foregroundStyle(Palette.background)
                        .frame(width: 42, height: 42).background(Palette.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isPlaying ? "일시정지" : "재생")
                .help("재생 · 일시정지 (Space)")
                .disabled(!model.canPlay)
                .opacity(model.canPlay ? 1 : 0.45)
                seekButton("goforward.5", "5초 앞으로 (→)", model.playhead + 5)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(time(scrubbing ? scrubTime : model.playhead)) / \(time(model.duration ?? 0))")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                Text(model.isPlaying ? "Space  일시정지" : "Space  재생")
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }.fixedSize()
            Slider(value: Binding(get: { scrubbing ? scrubTime : model.playhead }, set: {
                scrubTime = $0
                if !scrubbing { model.seek($0) }
            }), in: 0...max(0.01, model.duration ?? 0)) { editing in
                if editing { scrubTime = model.playhead } else { model.seek(scrubTime) }
                scrubbing = editing
            }
            .accessibilityLabel("재생 위치").tint(Palette.accent)
            if !model.tracks.isEmpty {
                Picker("재생 소스", selection: Binding(get: { model.playOriginal }, set: model.selectSource)) {
                    Text("원본").tag(true)
                    Text(model.soloTrack == nil ? "선택 트랙" : "솔로").tag(false)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 125)
            }
            Picker("속도", selection: $model.speed) {
                Text("0.5×").tag(0.5)
                Text("0.75×").tag(0.75)
                Text("1×").tag(1.0)
            }
            .labelsHidden().frame(width: 70).help("재생 속도")
            if let active = model.activeTab {
                Divider().frame(height: 22)
                Menu {
                    ForEach(model.tracks.filter { model.scores[$0.id] != nil }) { track in
                        Button {
                            model.switchTab(track.id)
                        } label: {
                            if active == track.id { Label(track.title, systemImage: "checkmark") }
                            else { Text(track.title) }
                        }
                    }
                } label: { Image(systemName: "music.note.list") }
                .fixedSize().help("악보 트랙 바꾸기").accessibilityLabel("악보 트랙 바꾸기")
                Button { model.solo(active) } label: {
                    Image(systemName: "headphones").font(.system(size: 16))
                        .foregroundStyle(model.soloTrack == active ? Palette.accent : Palette.text)
                        .frame(width: 31, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.soloTrack == active ? "솔로 해제" : "현재 악보만 듣기")
                .help(model.soloTrack == active ? "이전 재생 선택으로 복귀" : "현재 악보만 듣기")
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(Palette.raised.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
        .disabled(model.work != nil)
    }

    private func seekButton(_ icon: String, _ label: String, _ position: Double) -> some View {
        Button { model.seek(position) } label: {
            Image(systemName: icon).font(.system(size: 16))
                .frame(width: 29, height: 36).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private var progressPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(model.message).font(.system(size: 12, weight: .medium))
                    Spacer()
                    if let progress = model.progress {
                        Text("\(Int(progress * 100))%").font(.system(size: 11, design: .monospaced))
                    }
                    Button("취소") { model.cancel() }.buttonStyle(AppButton())
                }
                if let progress = model.progress { ProgressView(value: progress).tint(Palette.accent) }
                else { ProgressView().controlSize(.small) }
            }
        }
    }

    private var tracksPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("감지된 트랙").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("선택 트랙 WAV 저장") { model.exportSelectedTracks() }
                        .buttonStyle(AppButton()).disabled(model.selectedTracks.isEmpty)
                }
                ForEach(model.tracks) { track in
                    HStack(spacing: 10) {
                        let combined = track.part == nil && model.tracks.contains { $0.stem == track.stem && $0.part != nil }
                        Toggle(combined ? track.title + " 전체" : track.title, isOn: Binding(get: { model.selectedTracks.contains(track.id) },
                                                          set: { model.setSelected(track.id, selected: $0) }))
                            .toggleStyle(.checkbox)
                        Spacer()
                        Button(model.soloTrack == track.id ? "솔로 해제" : "이 트랙만 재생") { model.solo(track.id, start: true) }
                            .buttonStyle(AppButton(primary: model.soloTrack == track.id))
                        if track.stem.tabInstrument != nil {
                            Button(model.scores[track.id] == nil ? "타브 만들기" : "타브 열기") {
                                model.transcribe(track)
                            }
                            .disabled(model.work != nil)
                            .accessibilityIdentifier("\(track.id)-tab")
                        }
                    }
                    .buttonStyle(AppButton())
                    .padding(8)
                    .background(Palette.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
