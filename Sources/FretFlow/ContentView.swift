import SwiftUI
import AppKit
import FretCore

struct ContentView: View {
    @ObservedObject var model: AppModel
    @Binding var showGuide: Bool
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 190)
            Rectangle().fill(Palette.line.opacity(0.6)).frame(width: 1)
            switch model.page {
            case .studio:
                scrollablePage(showTitle: true) {
                    if let error = model.error { errorBanner(error) }
                    studio
                }
            case .tuner:
                scrollablePage { TunerView(model: model) }
            case .library:
                scrollablePage(showTitle: true) { library }
            case .separation:
                SeparationView(model: model.separation)
            }
        }
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .preferredColorScheme(.dark)
        .frame(minWidth: 1100, minHeight: 760)
        .onChange(of: model.key) { _, _ in refreshSelectedRecommendation() }
        .onChange(of: model.easyOnly) { _, _ in refreshSelectedRecommendation() }
        .sheet(isPresented: $showGuide) { guide }
    }

    private func scrollablePage<Content: View>(showTitle: Bool = false,
                                               @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if showTitle {
                    Text(model.page.rawValue)
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                }
                content()
            }.padding(30)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "waveform.path").font(.system(size: 27, weight: .semibold)).foregroundStyle(Palette.accent)
                Text("FretFlow").font(.system(size: 21, weight: .semibold, design: .rounded))
            }.padding(.top, 34)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(AppPage.allCases, id: \.self) { page in
                    Button { model.goTo(page) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: page.icon).frame(width: 18)
                            Text(page.rawValue).font(.system(size: 12, weight: model.page == page ? .semibold : .regular))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 13)
                        .foregroundStyle(model.page == page ? Palette.accent : Palette.muted)
                        .background(model.page == page ? Palette.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.page == page ? .isSelected : [])
                }
            }.padding(.top, 26)
            Spacer(minLength: 14)
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("v\(version)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.muted)
                    .accessibilityLabel("버전 \(version)")
            }
        }.padding(.horizontal, 18).padding(.bottom, 25).background(Palette.sidebar)
    }

    private var studio: some View {
        VStack(spacing: 18) {
            controls
            MetronomeControls(metronome: model.metronome, micActive: model.isListening && model.mode == .microphone)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 18) {
                    currentCard
                    fingeringCard
                }.frame(maxWidth: .infinity)
                VStack(spacing: 18) {
                    nextCard
                    historyCard
                    spectrumCard
                }.frame(maxWidth: .infinity)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            HStack(spacing: 3) {
                ForEach(InputMode.allCases, id: \.self) { mode in
                    Button { model.switchMode(mode) } label: {
                        Label(mode.rawValue, systemImage: mode == .demo ? "play.rectangle" : "mic")
                            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).padding(.vertical, 9)
                            .foregroundStyle(model.mode == mode ? Palette.text : Palette.muted)
                            .background(model.mode == mode ? Palette.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).disabled(model.requestingPermission)
                }
            }.padding(3).background(Palette.panel, in: RoundedRectangle(cornerRadius: 11))
            Text("추천").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(Palette.muted).padding(.leading, 6)
            Picker("추천 방식", selection: $model.key) {
                Text("자유 추천").tag(Optional<MusicalKey>.none)
                ForEach(MusicalKey.allCases) { Text("키 고정 · " + $0.rawValue).tag(Optional($0)) }
            }.labelsHidden().frame(width: 155)
            Text("카포").font(.system(size: 10)).foregroundStyle(Palette.muted)
            Picker("카포 프렛", selection: Binding(get: { model.capoFret }, set: model.setCapoFret)) {
                Text("없음").tag(0)
                ForEach(1...12, id: \.self) { Text("\($0)프렛").tag($0) }
            }
            .labelsHidden().frame(width: 82)
            .help("실제 카포를 끼운 프렛을 선택하세요. 코드 성분은 실음으로, 타브 번호는 카포 기준으로 표시해요.")
            Spacer(minLength: 6)
            Toggle("쉬운 운지", isOn: $model.easyOnly).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)).tint(Palette.accent)
            Button { model.toggleListening() } label: {
                Label(model.isListening ? "일시정지" : model.mode == .demo ? "데모 시작" : "마이크 시작", systemImage: model.isListening ? "pause.fill" : "play.fill")
            }.buttonStyle(AppButton(primary: true)).disabled(!model.connected || model.requestingPermission)
                .opacity(model.connected ? 1 : 0.5).keyboardShortcut(.space, modifiers: [])
        }
    }

    private var currentCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 0) {
                Text("현재 코드").font(.system(size: 15, weight: .semibold))
                HStack(alignment: .center, spacing: 20) {
                    practiceChordName(model.currentChord, capoFret: model.capoFret, size: 78,
                                      color: model.currentChord == nil ? Palette.muted.opacity(0.35) : Palette.accent)
                        .frame(width: model.capoFret > 0 ? 188 : 155, alignment: .leading)
                    VStack(alignment: .leading, spacing: 10) {
                        if let chord = model.currentChord {
                            let shape = model.shape(for: chord)
                            Text(shape.quality.label).font(.system(size: 12)).foregroundStyle(Palette.muted)
                            Text(chord.notes.joined(separator: " · "))
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                        }
                    }
                    Spacer(minLength: 0)
                }.frame(height: 118)
                currentTab
                WaveformView(samples: model.waveform, active: model.isListening).frame(height: 29).padding(.vertical, 8)
                HStack(spacing: 6) {
                    Circle().fill(model.isListening ? Palette.accent : Palette.muted).frame(width: 5, height: 5)
                    Text(model.statusText).font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(2)
                    Spacer(minLength: 0)
                }.frame(minHeight: 28, alignment: .leading)
                Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 13)
                HStack {
                    if let expected = model.expectedDemoChord {
                        Text("데모 코드 \(expected)").font(.system(size: 11)).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    Menu {
                        ForEach(0..<12) { root in
                            Menu(ChordLibrary.rootNames[root]) {
                                ForEach(ChordLibrary.all.filter { $0.root == root }) { shape in
                                    let sounding = shape.transposed(by: model.capoFret)
                                    Button(model.capoFret > 0 ? "\(shape.id) · 실음 \(sounding.id)" : shape.id) {
                                        model.chooseManually(sounding)
                                    }
                                }
                            }
                        }
                    } label: { Text("코드 직접 선택").font(.system(size: 10)) }
                        .menuStyle(.borderlessButton).fixedSize()
                }
            }
        }
    }

    private func practiceChordName(_ chord: GuitarChord?, capoFret: Int, size: CGFloat, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: size >= 36 ? 8 : 5) {
            Text(chord?.transposed(by: -capoFret).id ?? "—")
                .font(.system(size: size, weight: .medium, design: .rounded))
                .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.40)
            if let chord, capoFret > 0 {
                Text("실음 \(chord.id)")
                    .font(.system(size: size >= 36 ? 11 : 9, weight: .medium))
                    .foregroundStyle(Palette.muted).fixedSize()
            }
        }
    }

    private var currentTab: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("현재 코드 타브").font(.system(size: 13, weight: .semibold))
                Text(model.capoFret > 0 ? "표준 예시 운지 · 0은 카포 위치" : "표준 예시 운지 · 0은 개방현")
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
                Text("x는 치지 않는 줄").font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            if let chord = model.currentChord {
                Text(model.shape(for: chord).tab)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.accent).fixedSize()
                    .textSelection(.enabled)
            } else {
                Text("코드 입력 대기").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 13).frame(minHeight: 110)
        .background(Palette.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private var nextCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 15) {
                Text("코드 추천").font(.system(size: 15, weight: .semibold))
                if model.recommendations.isEmpty {
                    VStack(spacing: 15) {
                        Text(model.currentChord == nil ? "인식된 코드가 없습니다." : "현재 키와 운지 조건에 맞는 코드가 없습니다.")
                            .font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(Palette.muted)
                        Button(model.currentChord == nil ? "C 코드 예시" : "운지 제한 해제") {
                            if model.currentChord == nil {
                                model.chooseManually(ChordLibrary.chord("C")!.transposed(by: model.capoFret))
                            }
                            else { model.easyOnly = false }
                        }.buttonStyle(AppButton())
                    }.frame(maxWidth: .infinity).frame(minHeight: 108)
                } else {
                    VStack(spacing: 9) {
                        ForEach(model.recommendations) { recommendation in
                            Button { model.selectedChord = recommendation.chord } label: {
                                HStack(spacing: 13) {
                                    practiceChordName(recommendation.chord, capoFret: model.capoFret, size: 24, color: Palette.text)
                                        .frame(width: model.capoFret > 0 ? 111 : 82, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(recommendation.tag).font(.system(size: 11, weight: .medium))
                                        Text(recommendation.reason).font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.down.right").font(.system(size: 13)).foregroundStyle(Palette.accent)
                                }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(model.selectedChord.id == recommendation.id ? Palette.accent.opacity(0.08) : Palette.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.selectedChord.id == recommendation.id ? Palette.accent.opacity(0.4) : .clear, lineWidth: 1))
                            }.buttonStyle(.plain).help(recommendation.reason)
                        }
                    }
                }
            }
        }
    }

    private var fingeringCard: some View {
        let shape = model.shape(for: model.selectedChord)
        return Panel {
            VStack(alignment: .leading, spacing: 15) {
                Text("선택 코드 운지").font(.system(size: 15, weight: .semibold))
                HStack(alignment: .top, spacing: 18) {
                    ChordDiagram(chord: shape).frame(width: 175, height: 195)
                    VStack(alignment: .leading, spacing: 9) {
                        practiceChordName(model.selectedChord, capoFret: model.capoFret, size: 36, color: Palette.accent)
                        if model.capoFret > 0 {
                            Text("카포 \(model.capoFret)프렛").font(.system(size: 11)).foregroundStyle(Palette.muted)
                        }
                        Text(shape.fingering).font(.system(size: 12, weight: .medium, design: .monospaced)).padding(.vertical, 5)
                        Text("1 검지  2 중지\n3 약지  4 소지").font(.system(size: 10)).foregroundStyle(Palette.muted).lineSpacing(5)
                        Button { model.play(model.selectedChord, usingCapo: true) } label: { Label("소리 듣기", systemImage: "speaker.wave.2") }
                            .buttonStyle(AppButton()).disabled(model.isListening && model.mode == .microphone)
                            .help("마이크 분석 중에는 피드백 방지를 위해 재생을 쉬어요.")
                    }.padding(.top, 10)
                }
                Text(model.capoFret > 0 ? "프렛 번호는 카포 기준 · ○ 카포 위치 · × 치지 않는 현"
                                        : "왼쪽부터 낮은 E현 → 높은 e현 · ○ 개방현 · × 치지 않는 현")
                    .font(.system(size: 9)).foregroundStyle(Palette.muted)
            }
        }
    }

    private var spectrumCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 13) {
                Text("감지된 음").font(.system(size: 15, weight: .semibold))
                ChromaView(values: model.analysis?.chroma ?? [])
            }
        }
    }

    private var historyCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("인식 기록").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("지우기") { model.clearHistory() }.buttonStyle(.plain).font(.system(size: 9)).foregroundStyle(Palette.muted)
                }
                if model.history.isEmpty {
                    Text("기록 없음").font(.system(size: 11)).foregroundStyle(Palette.muted).frame(height: 31)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(model.history.enumerated()), id: \.offset) { index, played in
                                if index > 0 { Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(Palette.muted) }
                                let isLatest = index == model.history.count - 1
                                practiceChordName(played.chord, capoFret: played.capoFret, size: 12, color: isLatest ? Palette.accent : Palette.text)
                                    .padding(.horizontal, 11).padding(.vertical, 8)
                                    .background(isLatest ? Palette.accent.opacity(0.13) : Palette.raised, in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                    }
                }
            }
        }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                TextField("코드 검색 · F#m, Bb, Cmaj7…", text: $model.libraryFilter).textFieldStyle(.roundedBorder).frame(width: 230)
                Picker("코드 유형", selection: $model.libraryQuality) {
                    Text("모든 유형").tag(Optional<ChordQuality>.none)
                    ForEach(ChordQuality.allCases) { Text($0.label).tag(Optional($0)) }
                }.labelsHidden().frame(width: 115)
                Spacer()
                Text("표준 튜닝 · E A D G B e").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
            }
            let chords = ChordLibrary.search(model.libraryFilter, quality: model.libraryQuality)
            Text("\(chords.count)개 코드 · # / ♯, b / ♭ 모두 검색할 수 있어요.").font(.system(size: 10)).foregroundStyle(Palette.muted)
            if chords.isEmpty { Text("일치하는 코드가 없어요. C, G, Am처럼 검색해 보세요.").foregroundStyle(Palette.muted).padding(.vertical, 30) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16)], spacing: 16) {
                ForEach(chords) { chord in
                    Panel {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack { Text(chord.id).font(.system(size: 27, weight: .medium, design: .rounded)).lineLimit(1).minimumScaleFactor(0.65); Spacer() }
                            ChordDiagram(chord: chord, compact: true).frame(height: 170)
                            Text(chord.notes.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(Palette.muted)
                            HStack {
                                Button { model.play(chord) } label: { Image(systemName: "speaker.wave.2") }.buttonStyle(AppButton()).accessibilityLabel("소리 듣기")
                                Button("연습하기") { model.chooseManually(chord); model.selectedChord = chord; model.goTo(.studio) }.buttonStyle(AppButton())
                            }
                        }
                    }
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.orange)
            Text(message).font(.system(size: 12)).lineSpacing(4)
            Spacer()
            if !model.connected { Button("다시 연결") { model.launchBackend() }.buttonStyle(.plain).foregroundStyle(Palette.accent) }
            if model.mode == .microphone { Button("마이크 설정") { model.openMicrophoneSettings() }.buttonStyle(.plain).foregroundStyle(Palette.accent) }
            Button { model.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
        }.padding(15).background(Palette.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("사용 가이드").font(.system(size: 21, weight: .semibold))
            guideRow("연습 스튜디오", "마이크를 시작하고 기타 코드를 연주하세요. 카포를 쓴다면 프렛을 먼저 선택하세요. 데모 모드는 마이크 없이 사용할 수 있습니다.")
            guideRow("기타 튜너", "맞출 줄을 선택한 뒤 한 줄씩 튕겨 주세요.")
            guideRow("코드 라이브러리", "코드 이름을 검색하여 표준 운지와 소리를 확인할 수 있습니다.")
            guideRow("음원 분리", "8분 이하의 파일 또는 YouTube 링크를 열어 악기를 나눕니다. 기타·베이스 타브는 재생 중에 따라 보거나 직접 편집할 수 있습니다.")
            HStack {
                Spacer()
                Button("닫기") { showGuide = false }
                    .buttonStyle(AppButton(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 460).background(Palette.background).foregroundStyle(Palette.text)
    }

    private func guideRow(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func refreshSelectedRecommendation() {
        if let next = model.recommendations.first { model.selectedChord = next.chord }
    }
}
