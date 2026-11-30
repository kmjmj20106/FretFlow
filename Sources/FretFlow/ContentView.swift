import SwiftUI
import AppKit
import FretCore

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var showGuide = false
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 190)
            Rectangle().fill(Palette.line.opacity(0.6)).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if model.page != .tuner {
                        header
                        if let error = model.error { errorBanner(error) }
                    }
                    switch model.page {
                    case .studio: studio
                    case .tuner: TunerView(model: model)
                    case .library: library
                    case .network: network
                    }
                    if model.page != .tuner { footer }
                }.padding(30)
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

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "waveform.path").font(.system(size: 27, weight: .semibold)).foregroundStyle(Palette.accent)
                Text("fretflow").font(.system(size: 25, weight: .bold, design: .rounded)).tracking(-1.5)
            }.padding(.top, 34).padding(.bottom, 7)
            Text("FOLLOW YOUR SOUND").font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(1.5).foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 9) {
                Eyebrow(text: "WORKSPACE").padding(.bottom, 6)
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
                    }.buttonStyle(.plain)
                }
            }.padding(.top, 45)
            Spacer(minLength: 60)
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "leaf").font(.system(size: 21)).foregroundStyle(Palette.accent)
                Text("작은 연주에서,\n다음 아이디어로.").font(.system(size: 13, weight: .medium)).lineSpacing(5)
                Text("듣고, 발견하고, 이어서 연주하세요.").font(.system(size: 10)).foregroundStyle(Palette.muted).lineSpacing(4)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.raised.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            Button { showGuide = true } label: { Label("사용 가이드", systemImage: "questionmark.circle").font(.system(size: 12)) }
                .buttonStyle(.plain).foregroundStyle(Palette.muted).padding(.top, 25)
            HStack(spacing: 6) {
                Circle().fill(model.connected ? Palette.accent : Palette.orange).frame(width: 5, height: 5)
                Text(model.connected ? "LOCAL ENGINE ONLINE" : "ENGINE OFFLINE").font(.system(size: 8, design: .monospaced)).tracking(0.5)
            }.foregroundStyle(Palette.muted).padding(.top, 20).padding(.bottom, 10)
            Text("v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev") + "  /  macOS")
                .font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted.opacity(0.5))
        }.padding(.horizontal, 18).padding(.bottom, 25).background(Palette.sidebar)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 9) {
                Eyebrow(text: model.page == .studio ? "LISTEN. DISCOVER. KEEP PLAYING." : model.page == .library ? "A LITTLE HELP FOR YOUR FINGERS" : "REAL AUDIO. REAL TCP.")
                Text(model.page == .studio ? "Find your next chord." : model.page == .library ? "Your chord collection." : "Behind the sound.")
                    .font(.system(size: 32, weight: .semibold, design: .rounded)).tracking(-0.9)
                Text(model.page == .studio ? "지금 치는 코드에서, 다음 연주까지." : model.page == .library ? "12개 근음 · 8가지 유형 · \(ChordLibrary.all.count)개 코드, 손끝에 익혀보세요." : "오디오가 코드가 되기까지, 실제 통신을 확인하세요.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            Spacer()
            HStack(spacing: 7) {
                Image(systemName: "lock.shield").font(.system(size: 11))
                Text("ON YOUR MAC").font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1)
            }.foregroundStyle(Palette.muted).padding(10).background(Palette.panel, in: Capsule()).padding(.top, 5)
        }
    }

    private var studio: some View {
        VStack(spacing: 18) {
            controls
            MetronomeControls(metronome: model.metronome, micActive: model.isListening && model.mode == .microphone)
            HStack(alignment: .top, spacing: 18) {
                currentCard.frame(maxWidth: .infinity)
                nextCard.frame(maxWidth: .infinity)
            }
            HStack(alignment: .top, spacing: 18) {
                fingeringCard.frame(maxWidth: .infinity)
                VStack(spacing: 18) { spectrumCard; historyCard }.frame(maxWidth: .infinity)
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
                HStack {
                    Eyebrow(text: "NOW PLAYING")
                    Spacer()
                    Chip(text: model.manualSelection ? "MANUAL" : model.mode == .demo ? "DEMO INPUT" : model.isListening ? "LIVE INPUT" : "MIC READY", color: model.mode == .demo ? Palette.orange : Palette.accent)
                }
                HStack(alignment: .center, spacing: 20) {
                    practiceChordName(model.currentChord, capoFret: model.capoFret, size: 78,
                                      color: model.currentChord == nil ? Palette.muted.opacity(0.35) : Palette.accent)
                        .frame(width: model.capoFret > 0 ? 188 : 155, alignment: .leading)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.currentChord.map { model.shape(for: $0).title } ?? "Ready when you are")
                            .font(.system(size: 16, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        HStack(spacing: 5) { ForEach(model.currentChord?.notes ?? ["?"], id: \.self) { Chip(text: $0, color: Palette.muted) } }
                        if let analysis = model.analysis, model.currentChord?.id == analysis.chord, model.currentChord != nil, !model.manualSelection {
                            Text("패턴 유사도 \(Int(analysis.similarity * 100)) / 100").font(.system(size: 10)).foregroundStyle(Palette.muted)
                                .help("코드 패턴과의 유사도이며, 인식 정확도나 확률이 아닙니다.")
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
                    Text(model.expectedDemoChord.map { "샘플 정답: \($0)" } ?? "다르게 들렸나요?").font(.system(size: 10)).foregroundStyle(Palette.muted)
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
                HStack { Eyebrow(text: "WHERE TO NEXT?"); Spacer(); Text(model.key == nil ? "자유 추천" : "키 고정").font(.system(size: 10)).foregroundStyle(Palette.muted) }
                Text("다음엔 이 코드를 쳐볼까요?").font(.system(size: 16, weight: .semibold))
                Text(model.recommendationContext).font(.system(size: 9)).foregroundStyle(Palette.muted).lineLimit(2)
                if model.recommendations.isEmpty {
                    VStack(spacing: 15) {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 28, weight: .light)).foregroundStyle(Palette.muted)
                        Text(model.currentChord == nil ? "첫 코드를 들으면\n어울리는 다음 코드를 제안해요." : "현재 키와 쉬운 운지 조건을\n모두 만족하는 후보가 없어요.").font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(Palette.muted).lineSpacing(6)
                        Button(model.currentChord == nil ? "C 코드로 먼저 둘러보기" : "운지 제한 풀기") {
                            if model.currentChord == nil {
                                model.chooseManually(ChordLibrary.chord("C")!.transposed(by: model.capoFret))
                            }
                            else { model.easyOnly = false }
                        }.buttonStyle(AppButton())
                    }.frame(maxWidth: .infinity).frame(height: 228)
                } else {
                    VStack(spacing: 9) {
                        ForEach(Array(model.recommendations.enumerated()), id: \.element.id) { index, recommendation in
                            Button { model.selectedChord = recommendation.chord } label: {
                                HStack(spacing: 13) {
                                    Text(String(format: "%02d", index + 1)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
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
                    Text("후보를 누르면 아래에 운지법이 표시돼요.").font(.system(size: 9)).foregroundStyle(Palette.muted)
                }
            }.frame(minHeight: 300, alignment: .top)
        }
    }

    private var fingeringCard: some View {
        let shape = model.shape(for: model.selectedChord)
        return Panel {
            VStack(alignment: .leading, spacing: 15) {
                HStack { Eyebrow(text: "PUT YOUR FINGERS HERE"); Spacer(); Chip(text: shape.positionLabel) }
                HStack(alignment: .top, spacing: 18) {
                    ChordDiagram(chord: shape).frame(width: 175, height: 195)
                    VStack(alignment: .leading, spacing: 9) {
                        practiceChordName(model.selectedChord, capoFret: model.capoFret, size: 36, color: Palette.accent)
                        Text(model.capoFret > 0 ? "카포 \(model.capoFret)프렛" : shape.title)
                            .font(.system(size: 11)).foregroundStyle(Palette.muted)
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
                HStack { Eyebrow(text: "THE NOTES INSIDE"); Spacer(); Text("12 pitch classes").font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted) }
                ChromaView(values: model.analysis?.chroma ?? [])
            }
        }
    }

    private var historyCard: some View {
        Panel {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Eyebrow(text: "YOUR PROGRESSION")
                    Spacer()
                    Button("지우기") { model.clearHistory() }.buttonStyle(.plain).font(.system(size: 9)).foregroundStyle(Palette.muted)
                }
                if model.history.isEmpty {
                    Text("연주한 코드가 이곳에 쌓여요.").font(.system(size: 11)).foregroundStyle(Palette.muted).frame(height: 31)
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
                Text("STANDARD TUNING  ·  E A D G B e").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
            }
            let chords = ChordLibrary.search(model.libraryFilter, quality: model.libraryQuality)
            Text("\(chords.count)개 코드 · # / ♯, b / ♭ 모두 검색할 수 있어요.").font(.system(size: 10)).foregroundStyle(Palette.muted)
            if chords.isEmpty { Text("일치하는 코드가 없어요. C, G, Am처럼 검색해 보세요.").foregroundStyle(Palette.muted).padding(.vertical, 30) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16)], spacing: 16) {
                ForEach(chords) { chord in
                    Panel {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack { Text(chord.id).font(.system(size: 27, weight: .medium, design: .rounded)).lineLimit(1).minimumScaleFactor(0.65); Spacer(); Text(chord.positionLabel).font(.system(size: 8, design: .monospaced)).foregroundStyle(Palette.muted) }
                            ChordDiagram(chord: chord, compact: true).frame(height: 170)
                            Text(chord.notes.joined(separator: " · ")).font(.system(size: 10)).foregroundStyle(Palette.muted)
                            HStack {
                                Button { model.play(chord) } label: { Image(systemName: "speaker.wave.2") }.buttonStyle(AppButton()).disabled(model.isListening && model.mode == .microphone)
                                Button("연습하기") { model.chooseManually(chord); model.selectedChord = chord; model.goTo(.studio) }.buttonStyle(AppButton())
                            }
                        }
                    }
                }
            }
            Text("표준 운지 예시예요. 소리만으로 실제로 짚은 프렛 위치를 알아내는 기능은 아니에요.").font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
    }

    private var network: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Chip(text: model.connected ? "TCP CONNECTED" : "DISCONNECTED", color: model.connected ? Palette.accent : Palette.orange)
                Text(model.endpoint).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.muted)
                Spacer()
                Button("서버 다시 연결") { model.launchBackend() }.buttonStyle(AppButton())
            }
            HStack(spacing: 12) {
                metric("RESPONSE TIME", value: String(format: "%.1f", model.roundTripMs), unit: "ms", detail: "전송 + 서버 분석 + 응답")
                metric("SERVER ANALYSIS", value: String(format: "%.1f", model.processingMs), unit: "ms", detail: "서버 내부 코드 분석 시간")
                metric("AUDIO SENT", value: String(format: "%.1f", Double(model.sentBytes) / 1024), unit: "KiB", detail: "프레임 헤더 포함 앱 데이터")
                metric("RESPONSES", value: String(model.completed), unit: "frames", detail: "응답으로 확인한 분석 요청")
            }
            Panel {
                VStack(alignment: .leading, spacing: 20) {
                    Eyebrow(text: "ONE CONNECTION, TWO DIRECTIONS")
                    HStack(spacing: 16) {
                        flowNode("macOS 앱", subtitle: model.mode == .demo ? "합성 PCM 샘플" : "마이크 · PCM Float32", icon: "laptopcomputer")
                        Image(systemName: "arrow.left.arrow.right").foregroundStyle(Palette.accent)
                        flowNode("TCP / 127.0.0.1", subtitle: "4-byte 길이 + 메시지", icon: "network")
                        Image(systemName: "arrow.left.arrow.right").foregroundStyle(Palette.accent)
                        flowNode("FretServer", subtitle: "별도 프로세스 · FFT 분석", icon: "cpu")
                    }
                    Text("TCP는 메시지 경계가 없는 바이트 스트림이에요. 수신 버퍼에서 4바이트 길이를 먼저 읽고, 전체 메시지가 모이면 분석해요. 잘리거나 합쳐져 도착한 데이터도 같은 방식으로 복원해요.")
                        .font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(5)
                    HStack(spacing: 20) {
                        Text("마지막 응답 #\(model.lastSequence)")
                        Text("수신 \(model.receivedBytes) B")
                        Text("분석 대기로 건너뛴 입력 \(model.skipped)개")
                    }.font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.accent)
                    Text("건너뛴 입력은 앱의 대기열 제어이며 TCP 패킷 손실이 아닙니다. 응답 시간에는 분석 시간이 포함되므로 순수 네트워크 RTT와 다릅니다.")
                        .font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
            }
            Panel {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Eyebrow(text: "LIVE APPLICATION MESSAGES")
                        Spacer()
                        Button("Wireshark 필터 복사") {
                            let port = model.endpoint.split(separator: ":").last.map(String.init) ?? "0"
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString("tcp.port == \(port)", forType: .string)
                        }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(Palette.accent).disabled(!model.connected)
                    }
                    Text("패킷 캡처는 lo0 인터페이스에서 진행하세요. 아래는 앱 메시지 기록이며, 실제 TCP 세그먼트 목록은 아닙니다.").font(.system(size: 10)).foregroundStyle(Palette.muted)
                    if model.events.isEmpty { Text("데모 또는 마이크를 시작하면 통신 기록이 표시돼요.").font(.system(size: 12)).foregroundStyle(Palette.muted).padding(.vertical, 30) }
                    ForEach(model.events.prefix(14)) { event in
                        HStack(spacing: 15) {
                            Text(event.time, style: .time).frame(width: 75, alignment: .leading).foregroundStyle(Palette.muted)
                            Text(event.direction).foregroundStyle(event.direction == "IN" ? Palette.accent : Palette.orange).frame(width: 30, alignment: .leading)
                            Text(event.detail).lineLimit(1)
                            Spacer(minLength: 0)
                        }.font(.system(size: 10, design: .monospaced)).padding(.vertical, 3)
                    }
                }
            }
        }
    }

    private func metric(_ title: String, value: String, unit: String, detail: String) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 11) {
                Eyebrow(text: title)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value).font(.system(size: 27, weight: .medium, design: .rounded)).foregroundStyle(Palette.accent)
                    Text(unit).font(.system(size: 10)).foregroundStyle(Palette.muted)
                }
                Text(detail).font(.system(size: 9)).foregroundStyle(Palette.muted)
            }
        }
    }

    private func flowNode(_ title: String, subtitle: String, icon: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 24, weight: .light)).foregroundStyle(Palette.accent)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(subtitle).font(.system(size: 10)).foregroundStyle(Palette.muted)
        }.frame(maxWidth: .infinity).padding(18).background(Palette.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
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

    private var footer: some View {
        HStack {
            Text(model.mode == .demo ? "DEMO · 합성 샘플로 동작 확인 · 실제 기타 인식 성능은 별도 테스트가 필요해요." : "MIC · 표준 튜닝 · 기타 한 대 · 한 코드를 치고 약 1초 유지해 주세요.")
            Spacer()
            Text("TCP / LOCAL").font(.system(size: 9, design: .monospaced))
        }.font(.system(size: 9)).foregroundStyle(Palette.muted.opacity(0.7))
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 22) {
            Eyebrow(text: "WELCOME TO FRETFLOW")
            Text("기타와 함께, 천천히 시작해요.").font(.system(size: 24, weight: .semibold, design: .rounded))
            guideRow("01", "지금은 데모로 둘러보기", "데모 시작을 누르면 합성 기타 샘플이 실제 TCP 분석 서버를 거쳐 코드로 표시돼요. 소리 듣기 버튼으로 참고음을 재생할 수 있어요.")
            guideRow("02", "준비되면 마이크 켜기", "표준 튜닝(E A D G B e)으로 맞추고 마이크 접근을 허용해 주세요. 현재 macOS 기본 입력 장치의 첫 번째 채널을 사용해요. 기타 한 대로 코드를 한 번 치고 약 1초 유지해 주세요.")
            guideRow("03", "다음 코드와 운지 확인하기", "기본은 키 선택 없는 자유 추천이에요. 최근 8개 코드, 공통음과 음의 이동, 표시된 운지의 이동을 참고해 자연스러운 연결·색채·의외의 전개를 하나씩 제안해요. 키 고정을 선택하면 해당 조성 안에서 추천해요. 후보를 누르면 손가락 위치를 볼 수 있어요. 소리 듣기는 마이크 분석을 멈춘 뒤 사용할 수 있어요.")
            guideRow("04", "TCP 통신 살펴보기", "TCP 모니터에서 별도 서버 프로세스와의 통신량, 응답 시간, 프레임 번호를 확인하세요. 녹음은 저장하거나 외부로 전송하지 않아요.")
            Text("지원: 12개 근음 × 메이저 · 마이너 · 7 · maj7 · m7 · sus2 · sus4 · add9 = \(ChordLibrary.all.count)개\n샵·플랫 이름으로 검색하고 유형별로 골라볼 수 있어요. sus2/sus4처럼 구성음이 같은 코드는 낮은 음을 참고하므로 기본 근음 위치로 연주해 주세요. 잡음·빠른 전환·아르페지오·대체 튜닝은 오인식할 수 있어요. 패턴 유사도는 정확도 확률이 아니에요.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(6)
            HStack { Spacer(); Button("시작하기") { showGuide = false }.buttonStyle(AppButton(primary: true)).keyboardShortcut(.defaultAction) }
        }.padding(32).frame(width: 560).background(Palette.background).foregroundStyle(Palette.text)
    }

    private func guideRow(_ number: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 15) {
            Text(number).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.accent).padding(.top, 2)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text).font(.system(size: 11)).foregroundStyle(Palette.muted).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func refreshSelectedRecommendation() {
        if let next = model.recommendations.first { model.selectedChord = next.chord }
    }
}
