import AppKit
import AVFoundation
import SwiftUI
import FretCore

enum InputMode: String, CaseIterable { case demo = "데모", microphone = "마이크" }
enum AppPage: String, CaseIterable { case studio = "연습 스튜디오", library = "코드 라이브러리", network = "TCP 모니터" }

final class AppModel: ObservableObject {
    @Published var page: AppPage = .studio
    @Published var mode: InputMode = .demo
    @Published var key: MusicalKey? = nil
    @Published var easyOnly = false
    @Published var isListening = false
    @Published var requestingPermission = false
    @Published var connected = false
    @Published var endpoint = "서버 시작 중…"
    @Published var error: String?
    @Published var currentChord: GuitarChord?
    @Published var selectedChord: GuitarChord = ChordLibrary.chord("Am")!
    @Published var manualSelection = false
    @Published var analysis: Analysis?
    @Published var history = [String]()
    @Published var waveform = [Float](repeating: 0, count: 100)
    @Published var level = 0.0
    @Published var roundTripMs = 0.0
    @Published var processingMs = 0.0
    @Published var sentBytes = 0
    @Published var receivedBytes = 0
    @Published var completed = 0
    @Published var skipped = 0
    @Published var events = [NetworkEvent]()
    @Published var expectedDemoChord: String?
    @Published var libraryFilter = ""
    @Published var libraryQuality: ChordQuality?
    @Published var lastSequence: UInt32 = 0

    private let client = TCPClient()
    private let capture = AudioCapture()
    private let player = ChordPlayer()
    private var server: Process?
    private var outputPipe: Pipe?
    private var bootID = UUID()
    private var stdoutBuffer = ""
    private var demoTimer: Timer?
    private var demoIndex = 0
    private var minimumSequence: UInt32 = 0
    private var candidateChord: String?
    private var missingSince: TimeInterval?
    private var observers = [NSObjectProtocol]()
    private let demoProgression = ["C", "G", "Am", "F", "Cmaj7", "Am7", "Dm7", "G7", "Cadd9", "Dsus4", "D", "F#m", "Bb", "C"]

    private var recommendationCacheKey = ""
    private var recommendationCache = [Recommendation]()
    var recommendationContext: String {
        if let key { return "키 고정 · " + key.rawValue }
        guard Set(history).count >= 3 else { return "자유 추천 · 연주 흐름을 기다려요" }
        return "흐름 참고 · " + Harmony.inferKeys(history: history).prefix(2).map { $0.key.rawValue }.joined(separator: " / ")
    }
    var recommendations: [Recommendation] {
        guard let currentChord else { return [] }
        let signature = currentChord.id + (key?.rawValue ?? "free") + String(easyOnly) + history.joined(separator: ",")
        if recommendationCacheKey != signature {
            recommendationCache = Harmony.recommend(after: currentChord.id, key: key, history: history, easyOnly: easyOnly)
            recommendationCacheKey = signature
        }
        return recommendationCache
    }
    var statusText: String {
        if requestingPermission { return "마이크 권한을 확인하고 있어요" }
        if !connected { return "분석 서버 연결을 확인해 주세요" }
        if !isListening {
            if manualSelection { return "직접 선택한 코드예요" }
            return currentChord == nil ? "준비됐어요. 첫 코드를 들려주세요." : "일시정지 · 마지막 분석 결과예요"
        }
        if manualSelection { return "직접 선택한 코드 · 다음 분석을 기다려요" }
        if mode == .demo { return "합성 기타 샘플을 TCP 서버에서 분석하고 있어요" }
        switch analysis?.status {
        case "silence": return "기타 소리를 기다리고 있어요"
        case "unsupported": return "라이브러리의 \(ChordLibrary.all.count)개 지원 코드로 연주해 주세요"
        case "uncertain": return "코드를 한 번 치고 잠시 유지해 주세요"
        case "detected": return "듣고 있어요. 다음 코드를 이어 연주해 보세요."
        default: return "소리를 모으고 있어요…"
        }
    }

    init() {
        client.onState = { [weak self] ready, message in
            guard let self else { return }
            self.connected = ready
            if ready { self.endpoint = message; self.error = nil }
            else { self.error = message; self.stopListening() }
        }
        client.onEvent = { [weak self] direction, detail in
            guard let self else { return }
            self.events.insert(.init(direction: direction, detail: detail), at: 0)
            self.events = Array(self.events.prefix(60))
            self.refreshCounters()
        }
        client.onResponse = { [weak self] response, latency, _ in
            guard let self else { return }
            self.roundTripMs = latency; self.processingMs = response.processingMs
            self.lastSequence = response.sequence; self.refreshCounters()
            guard self.isListening, response.sequence >= self.minimumSequence else { return }
            if let error = response.error { self.error = error; return }
            guard let analysis = response.analysis else { return }
            self.analysis = analysis
            self.manualSelection = false
            if let chord = analysis.chord {
                self.missingSince = nil
                let confirmed = self.mode == .demo || self.candidateChord == chord
                self.candidateChord = chord
                if confirmed { self.accept(chord) }
            } else {
                self.candidateChord = nil
                // Keep short gaps from clearing the display faster at the new analysis cadence.
                let now = ProcessInfo.processInfo.systemUptime
                let since = self.missingSince ?? now
                self.missingSince = since
                if now - since >= 0.7, self.currentChord != nil { self.currentChord = nil }
            }
        }
        capture.onWindow = { [weak self] samples in
            guard let self, self.isListening, self.mode == .microphone else { return }
            self.client.send(samples: samples, sampleRate: LiveAudioWindows.sampleRate)
        }
        capture.onMeter = { [weak self] rms, waveform in
            guard let self, self.isListening, self.mode == .microphone else { return }
            self.level = rms; self.waveform = waveform
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.shutdown() })
        observers.append(NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isListening, self.mode == .microphone else { return }
            self.stopListening(); self.error = "오디오 입력 장치가 바뀌었어요. 마이크를 다시 시작해 주세요."
        })
        launchBackend()
    }

    func launchBackend() {
        stopListening()
        client.disconnect(); connected = false
        endpoint = "서버 시작 중…"; error = nil
        bootID = UUID()
        let token = bootID
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        server?.terminationHandler = nil
        if server?.isRunning == true { server?.terminate() }
        let executable = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("FretServer")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            error = "분석 서버를 찾지 못했어요. scripts/build-app.sh로 앱을 다시 빌드해 주세요."; return
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--port", "0", "--parent", String(ProcessInfo.processInfo.processIdentifier)]
        let pipe = Pipe(); outputPipe = pipe; stdoutBuffer = ""
        process.standardOutput = pipe
        process.standardError = FileHandle.standardError
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            guard let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                guard let self, self.bootID == token else { return }
                self.stdoutBuffer += text
                while let newline = self.stdoutBuffer.firstIndex(of: "\n") {
                    let line = String(self.stdoutBuffer[..<newline])
                    self.stdoutBuffer.removeSubrange(...newline)
                    if line.hasPrefix("READY "), let port = UInt16(line.dropFirst(6)) { self.client.connect(port: port) }
                }
            }
        }
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self, self.bootID == token else { return }
                self.client.disconnect(); self.connected = false; self.stopListening()
                self.error = "분석 서버가 종료됐어요 (\(process.terminationStatus)). 다시 연결해 주세요."
            }
        }
        do { try process.run(); server = process }
        catch { self.error = "서버 실행 실패: \(error.localizedDescription)" }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.bootID == token, !self.connected, self.error == nil else { return }
            self.error = "서버 시작이 지연되고 있어요. 다시 연결해 주세요."
        }
    }

    func switchMode(_ mode: InputMode) {
        guard self.mode != mode else { return }
        stopListening(); self.mode = mode; analysis = nil; currentChord = nil; manualSelection = false
    }

    func toggleListening() {
        if isListening { stopListening(); return }
        guard connected, !requestingPermission else { return }
        error = nil; player.stop()
        if mode == .demo { beginDemo(); return }
        requestingPermission = true
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                self.requestingPermission = false
                guard self.mode == .microphone, self.connected else { return }
                guard granted else {
                    self.error = "마이크 접근이 꺼져 있어요. 시스템 설정 → 개인정보 보호 및 보안 → 마이크에서 FretFlow를 허용해 주세요."
                    return
                }
                do {
                    self.resetRecognition()
                    try self.capture.start(); self.isListening = true
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func resetRecognition() {
        minimumSequence = client.sequence &+ 1
        candidateChord = nil; missingSince = nil
        currentChord = nil; analysis = nil; manualSelection = false
    }

    private func beginDemo() {
        resetRecognition(); isListening = true; demoIndex = 0
        sendDemo()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: true) { [weak self] _ in self?.sendDemo() }
    }

    private func sendDemo() {
        guard isListening, mode == .demo else { return }
        let chord = ChordLibrary.chord(demoProgression[demoIndex % demoProgression.count])!
        expectedDemoChord = chord.id; demoIndex += 1
        let samples = Synthesizer.chord(chord)
        waveform = stride(from: 0, to: samples.count, by: max(1, samples.count / 120)).map { samples[$0] }
        level = sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count))
        client.send(samples: samples, sampleRate: 22_050)
    }

    func stopListening() {
        demoTimer?.invalidate(); demoTimer = nil
        capture.stop(); isListening = false
        minimumSequence = client.sequence &+ 1
        level = 0; waveform = Array(repeating: 0, count: 100); expectedDemoChord = nil
    }

    private func accept(_ id: String) {
        guard let chord = ChordLibrary.chord(id) else { return }
        let changed = currentChord?.id != id
        if changed { currentChord = chord }
        if history.last != id { history.append(id); history = Array(history.suffix(16)) }
        if changed, let next = recommendations.first { selectedChord = next.chord }
    }

    func chooseManually(_ chord: GuitarChord) {
        // Ignore an already-in-flight analysis when the user corrects a chord.
        minimumSequence = client.sequence &+ 1
        candidateChord = nil; missingSince = nil
        accept(chord.id); manualSelection = true; analysis = nil
    }
    func play(_ chord: GuitarChord) {
        guard !(isListening && mode == .microphone) else { return }
        player.play(Synthesizer.chord(chord, duration: 1.5))
    }
    func clearHistory() { history.removeAll() }
    func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }
    private func refreshCounters() {
        sentBytes = client.sentBytes; receivedBytes = client.receivedBytes
        completed = client.completed; skipped = client.skipped
    }
    func shutdown() {
        bootID = UUID(); stopListening(); player.stop(); client.disconnect()
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        server?.terminationHandler = nil
        if server?.isRunning == true { server?.terminate() }
    }
}
