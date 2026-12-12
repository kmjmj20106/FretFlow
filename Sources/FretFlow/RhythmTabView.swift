import FretCore
import SwiftUI

struct RhythmTabView<Transport: View>: View {
    let title: String
    let score: TabScore
    @Binding var practicing: Bool
    let playhead: Double
    let playing: Bool
    let seek: (Double) -> Void
    let update: (TabScore) -> Void
    let save: () -> Void
    let savePDF: () -> Void
    let load: () -> Void
    let close: () -> Void
    let saveProject: () -> Void
    let regenerate: () -> Void
    let transport: Transport
    @State private var following = true
    @State private var selected: UUID?
    @State private var tempoEntry = ""
    @FocusState private var tempoFocused: Bool
    @State private var editing = false
    @State private var confirmingRebuild = false
    @State private var crowdedTempo = false
    @State private var grouped = [Int: [TabScoreNote]]()
    @State private var undoStack = [TabScore]()
    @State private var redoStack = [TabScore]()

    private var playTick: Int { score.tick(at: playhead) }
    private var playBar: Int { min(score.measureCount - 1, playTick / score.ticksPerBar) }
    private var current: TabScoreNote? { score.notes.first { $0.id == selected } }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                scoreHeader
                transport
                if !practicing { scoreOptions }
                if editing && !practicing { editor }
                if score.notes.isEmpty {
                    Text("확인된 음표가 없어요. 편집에서 음표를 추가할 수 있어요.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(Array(stride(from: 0, to: score.measureCount, by: score.measuresPerSystem)), id: \.self) { bar in
                                HStack(spacing: 0) {
                                    ForEach(bar..<bar + score.measuresPerSystem, id: \.self) { index in
                                        if index < score.measureCount { measure(index, systemStart: index == bar) }
                                        else { Color.clear.frame(maxWidth: .infinity) }
                                    }
                                }.id(bar)
                            }
                        }.padding(14)
                    }
                    .frame(maxHeight: .infinity)
                    .background(.white, in: RoundedRectangle(cornerRadius: 9))
                    .onChange(of: currentSystem) { _, value in
                        if following || practicing || !playing { proxy.scrollTo(value, anchor: .top) }
                    }
                    .onAppear { proxy.scrollTo(currentSystem, anchor: .top) }
                    .onChange(of: jumpRequest) { _, _ in proxy.scrollTo(currentSystem, anchor: .top) }
                }
            }
        }
        .confirmationDialog("이 트랙을 다시 분석할까요?", isPresented: $confirmingRebuild) {
            Button("타브 다시 만들기", role: .destructive, action: regenerate)
        } message: {
            Text("현재 트랙에서 편집한 음표는 새 분석 결과로 바뀝니다.")
        }
        .alert("이 BPM에서는 연속된 음표가 겹쳐요", isPresented: $crowdedTempo) {
            Button("확인", role: .cancel) {}
        } message: {
            Text("기존 악보를 유지했습니다. 더 높은 BPM을 입력하거나 음표 간격을 조정해 주세요.")
        }
        .onExitCommand {
            if practicing { practicing = false }
            else { selected = nil; editing = false }
        }
        .onAppear { refresh() }
        .onChange(of: score) { _, _ in refresh() }
    }

    private var scoreHeader: some View {
        HStack(spacing: 9) {
            Button(action: close) { Label("트랙", systemImage: "chevron.left") }
            Text("\(title) 타브").font(.system(size: 19, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 5)
            HStack(spacing: 5) {
                Button { seekBar(playBar - 1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("이전 마디").disabled(playBar == 0)
                Button("\(playBar + 1) / \(score.measureCount) 마디") { jumpRequest += 1 }
                    .monospacedDigit().help("재생 위치로")
                Button { seekBar(playBar + 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("다음 마디").disabled(playBar + 1 >= score.measureCount)
            }.buttonStyle(.borderless).fixedSize()
            Spacer(minLength: 5)
            if !practicing {
                Button(editing ? "편집 닫기" : "편집") { editing.toggle() }
                Menu("저장 및 관리") {
                    Button("프로젝트 저장", action: saveProject)
                    Button("편집본 저장", action: save)
                    Button("편집본 불러오기") {
                        load()
                        undoStack.removeAll()
                        redoStack.removeAll()
                    }
                    Divider()
                    Button("타브 다시 만들기") { confirmingRebuild = true }
                }.fixedSize()
                Button("PDF 저장", action: savePDF)
            }
            Button(practicing ? "집중 종료" : "집중 모드") {
                selected = nil
                editing = false
                practicing.toggle()
                jumpRequest += 1
            }.buttonStyle(AppButton(primary: true))
        }.buttonStyle(AppButton())
    }

    private func seekBar(_ bar: Int) {
        guard (0..<score.measureCount).contains(bar) else { return }
        seek(score.time(for: bar * score.ticksPerBar) + 0.001)
        jumpRequest += 1
    }

    private var scoreOptions: some View {
        HStack(spacing: 8) {
            TextField("BPM", text: $tempoEntry)
                .textFieldStyle(.roundedBorder).frame(width: 62).focused($tempoFocused).onSubmit(applyTempo)
            Button("BPM 적용", action: applyTempo).buttonStyle(AppButton())
            Text(score.tempoDetected ? "자동 추정" : "BPM 확인")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            Picker("박자표", selection: Binding(get: { score.beatsPerBar }, set: { value in
                var copy = score
                copy.beatsPerBar = value
                commit(copy)
            })) {
                ForEach(2...7, id: \.self) { Text("\($0)/4").tag($0) }
            }.labelsHidden().frame(width: 66)
            Spacer()
            Button {
                guard let previous = undoStack.popLast() else { return }
                redoStack.append(score)
                update(previous)
            } label: { Image(systemName: "arrow.uturn.backward") }
            .disabled(undoStack.isEmpty)
            .help("실행 취소").accessibilityLabel("실행 취소")
            Button {
                guard let next = redoStack.popLast() else { return }
                undoStack.append(score)
                update(next)
            } label: { Image(systemName: "arrow.uturn.forward") }
            .disabled(redoStack.isEmpty)
            .help("다시 실행").accessibilityLabel("다시 실행")
            Toggle("재생 따라가기", isOn: $following).toggleStyle(.switch).controlSize(.small)
        }
    }

    @State private var jumpRequest = 0
    private var currentSystem: Int { playBar / score.measuresPerSystem * score.measuresPerSystem }

    private func refresh() {
        tempoEntry = String(format: "%.1f", score.bpm)
        grouped = Dictionary(grouping: score.notes) { $0.tick / score.ticksPerBar }
        if current == nil { selected = nil }
    }

    private func commit(_ copy: TabScore) {
        guard copy != score else { return }
        if undoStack.count == 24 { undoStack.removeFirst() }
        undoStack.append(score)
        redoStack.removeAll()
        update(copy)
    }

    private func applyTempo() {
        tempoFocused = false
        guard let tempo = Double(tempoEntry.replacingOccurrences(of: ",", with: ".")), tempo.isFinite else {
            tempoEntry = String(format: "%.1f", score.bpm)
            return
        }
        var copy = score
        guard copy.setTempo(tempo) else {
            tempoEntry = String(format: "%.1f", score.bpm)
            crowdedTempo = true
            return
        }
        tempoEntry = String(format: "%.1f", copy.bpm)
        commit(copy)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                let existing = score.notes.first { $0.tick == playTick }
                Button(existing == nil ? "재생 위치에 음표 추가" : "재생 위치의 음표 선택") {
                    if let existing {
                        selected = existing.id
                        return
                    }
                    var frets = [Int?](repeating: nil, count: score.instrument.openNotes.count)
                    frets[0] = 0
                    let note = TabScoreNote(tick: playTick, length: 4, frets: frets)
                    var copy = score
                    copy.notes.append(note)
                    copy.sortNotes()
                    selected = note.id
                    commit(copy)
                }
                if let note = current {
                    Button("음표 삭제") {
                        var copy = score
                        copy.notes.removeAll { $0.id == note.id }
                        selected = nil
                        commit(copy)
                    }
                    Button("◀ 16분 이동") { move(note, by: -1) }
                        .disabled(note.tick == 0 || score.notes.contains { $0.tick == note.tick - 1 })
                    Button("16분 이동 ▶") { move(note, by: 1) }
                        .disabled(note.tick >= score.tick(at: score.duration) || score.notes.contains { $0.tick == note.tick + 1 })
                }
                Spacer()
                Stepper("박자 싱크 \(Int((score.offset * 1_000).rounded()))ms", onIncrement: {
                    alignBeat(0.025)
                }, onDecrement: { alignBeat(-0.025) }).fixedSize()
            }
            .buttonStyle(AppButton())
            if let note = current {
                HStack(spacing: 9) {
                    Picker("길이", selection: Binding(get: { note.length }, set: { length in
                        edit(note.id) { $0.length = length }
                    })) {
                        ForEach(TabScore.lengths, id: \.self) { Text(TabScore.rhythm($0)).tag($0) }
                    }.frame(width: 115)
                    Toggle("슬라이드", isOn: Binding(get: { note.slide }, set: { value in
                        edit(note.id) { $0.slide = value }
                    }))
                    Toggle("팜뮤트", isOn: Binding(get: { note.palmMute ?? false }, set: { value in
                        edit(note.id) { $0.palmMute = value }
                    }))
                    Spacer()
                    ForEach(note.frets.indices.reversed(), id: \.self) { string in
                        Picker("\(score.instrument.stringNames[string])", selection: Binding(
                            get: { note.frets[string] ?? -1 }, set: { fret in
                                edit(note.id) {
                                    if fret == -1 && $0.frets.compactMap({ $0 }).count == 1 && $0.frets[string] != nil { return }
                                    $0.frets[string] = fret == -1 ? nil : fret
                                    $0.chord = nil
                                }
                            })) {
                                Text("–").tag(-1)
                                ForEach(0...24, id: \.self) { Text(String($0)).tag($0) }
                            }.frame(width: 76)
                    }
                }
            }
        }
        .font(.system(size: 11))
        .padding(10)
        .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }

    private func edit(_ id: UUID, _ action: (inout TabScoreNote) -> Void) {
        var copy = score
        guard let index = copy.notes.firstIndex(where: { $0.id == id }) else { return }
        action(&copy.notes[index])
        copy.sortNotes()
        commit(copy)
    }

    private func move(_ note: TabScoreNote, by delta: Int) {
        edit(note.id) { $0.tick += delta }
        if !playing { seek(score.time(for: note.tick + delta) + 0.001) }
    }

    private func alignBeat(_ amount: Double) {
        var copy = score
        copy.offset = min(3, max(-3, copy.offset + amount))
        copy.tempoDetected = false
        commit(copy)
    }

    private func measure(_ bar: Int, systemStart: Bool) -> some View {
        let notes = grouped[bar, default: []]
        let first = bar * score.ticksPerBar
        let scale: CGFloat = 1.12
        let count = score.instrument.stringNames.count
        let active = bar == playBar
        let notation = TabMeasure(
            bar: bar, beatsPerBar: score.beatsPerBar, instrument: score.instrument,
            notes: notes, carriedNotes: grouped[bar - 2, default: []] + grouped[bar - 1, default: []],
            scale: scale, playPosition: active ? (playhead - score.offset) / score.tickSeconds : nil,
            selected: selected, systemStart: systemStart
        )
        return GeometryReader { geometry in
            let spacing = notation.spacing(in: geometry.size.width / scale) * scale
            let origin = notation.left * scale
            ZStack(alignment: .topLeading) {
                notation
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { value in
                        let tick = min(score.ticksPerBar - 1, max(0, Int((value.location.x - origin) / spacing)))
                        seek(score.time(for: first + tick) + 0.001)
                    })
                ForEach(notes) { note in
                    Button {
                        if practicing {
                            seek(score.time(for: note.tick) + 0.001)
                            return
                        }
                        // 예전 편집본에 같은 칸의 음표가 여러 개 있으면 다시 눌러 순환한다.
                        let peers = notes.filter { $0.tick == note.tick }
                        let index = peers.firstIndex { $0.id == selected } ?? -1
                        selected = peers[(index + 1) % peers.count].id
                        editing = true
                        seek(score.time(for: note.tick) + 0.001)
                    } label: {
                        Rectangle().fill(.clear).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: spacing, height: CGFloat(94 + 6 * count) * scale)
                    .position(x: origin + (CGFloat(note.tick - first) + 0.5) * spacing,
                              y: CGFloat(60 + 3 * count) * scale)
                    .accessibilityLabel("마디 \(bar + 1), \(TabScore.rhythm(note.length)), 프렛 \(note.frets.compactMap { $0 }.map(String.init).joined(separator: ", "))")
                }
            }
        }
        .frame(height: TabMeasure.height(strings: count, scale: scale))
    }
}
