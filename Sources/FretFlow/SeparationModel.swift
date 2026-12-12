import AppKit
import AVFoundation
import FretCore
import SwiftUI
import UniformTypeIdentifiers

enum SeparationStem: String, CaseIterable, Identifiable {
    case electricGuitar = "electric-guitar"
    case acousticGuitar = "acoustic-guitar"
    case guitar
    case bass
    case vocals
    case drums
    case keys

    var id: String { rawValue }
    var title: String {
        switch self {
        case .electricGuitar: return "일렉기타"
        case .acousticGuitar: return "통기타"
        case .guitar: return "기타"
        case .bass: return "베이스"
        case .vocals: return "보컬"
        case .drums: return "드럼"
        case .keys: return "건반"
        }
    }
    var tabInstrument: TabInstrument? {
        switch self {
        case .electricGuitar, .acousticGuitar, .guitar: return .guitar
        case .bass: return .bass
        case .vocals, .drums, .keys: return nil
        }
    }
}

@MainActor
final class SeparationModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    struct Track: Identifiable {
        let id: String
        let stem: SeparationStem
        let url: URL
        let part: Int?
        var title: String {
            if stem == .guitar, let part { return part == 1 ? "기타 왼쪽" : "기타 오른쪽" }
            return part.map { "\(stem.title) \($0)" } ?? stem.title
        }
    }

    enum Work: Equatable {
        case opening, importing, installing, separating, transcribing, openingProject, savingProject
    }
    private struct Project: Codable {
        struct Video: Codable {
            struct Anchor: Codable {
                let score: Double
                let video: Double
            }
            let id: String
            let offset: Double
            let selected: Bool
            let anchors: [Anchor]?
        }
        var version = 1
        let title: String
        let duration: Double
        let tracks: [String]
        let scores: [String: TabScore]
        let selectedTracks: Set<String>
        let activeTab: String?
        let playhead: Double
        let playOriginal: Bool
        let speed: Double
        let mode: String?
        let youtube: Video?
    }

    static let projectType = UTType(exportedAs: "com.fretflow.project", conformingTo: .archive)
    enum Mode: String, CaseIterable, Identifiable {
        case detailed, fast

        var id: Self { self }
        var title: String { self == .detailed ? "악기별" : "빠르게" }
        var detail: String { self == .detailed ? "일렉기타·통기타·건반 구분" : "기타 통합 · 피아노 중심 건반 분석" }
    }

    @Published var mode = Mode.detailed
    @Published private(set) var input: URL?
    @Published private(set) var inputTitle: String?
    @Published private(set) var duration: Double?
    @Published private(set) var work: Work?
    @Published private(set) var progress: Double?
    @Published private(set) var message = ""
    @Published private(set) var error: String?
    @Published private(set) var tracks = [Track]()
    @Published private(set) var scores = [String: TabScore]()
    @Published private(set) var activeTab: String?
    @Published private(set) var selectedTracks = Set<String>()
    @Published private(set) var isPlaying = false
    @Published private(set) var soloTrack: String?
    private var beforeSolo: (selected: Set<String>, original: Bool)?
    @Published private(set) var playhead = 0.0
    @Published private(set) var playOriginal = false {
        didSet {
            if playOriginal != oldValue { pausePlayback() }
        }
    }
    @Published var speed = 1.0 {
        didSet {
            for player in players { player.rate = Float(speed) }
        }
    }
    @Published private(set) var engineReady = false
    @Published private(set) var engineRecoveryAvailable = false

    private let fm = FileManager.default
    private var job = UUID()
    private var outputDirectory: URL?
    private var importedDirectory: URL?
    private var pendingDirectory: URL?
    private var process: Process?
    private var studioProcess: Process?
    private var studioURL: URL?
    private var task: Task<Void, Never>?
    private var players = [AVAudioPlayer]()
    private var playerTimer: Timer?
    private var referenceBeat: TabBeat?
    private var projectVideo: Project.Video?
    private var cancelProcess = false

    nonisolated private static let maximumSeconds = Double(TabTranscriber.maximumSeconds)
    private var engineDirectory: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FretFlow/Separation", isDirectory: true)
    }
    private var python: URL { engineDirectory.appendingPathComponent("venv/bin/python") }

    override init() {
        super.init()
        refreshEngine()
    }

    func refreshEngine() {
        let marker = engineDirectory.appendingPathComponent(".ready")
        engineReady = fm.isExecutableFile(atPath: python.path)
            && (try? String(contentsOf: marker, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)) == "htdemucs_6s+mega53-ensemble-v1"
    }

    private func resource(_ name: String) -> URL? {
        let locations = [
            Bundle.main.resourceURL?.appendingPathComponent("Separation/\(name)"),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("scripts/\(name)")
        ]
        return locations.compactMap { $0 }.first { fm.fileExists(atPath: $0.path) }
    }

    func chooseFile() {
        guard work == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "분리할 음원 선택"
        panel.allowedContentTypes = [.audio]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { select(url) }
    }

    func saveProject() {
        guard work == nil, let input, let duration else { return }
        guard let worker = projectWorker() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.projectType]
        panel.nameFieldStringValue = (inputTitle ?? "FretFlow") + ".fretflow"
        guard panel.runModal() == .OK, let destination = panel.url, let staging = makeTemporaryDirectory() else { return }
        let project = Project(title: inputTitle ?? "FretFlow", duration: duration, tracks: tracks.map(\.id),
                              scores: scores, selectedTracks: selectedTracks, activeTab: activeTab,
                              playhead: playhead, playOriginal: playOriginal, speed: speed, mode: mode.rawValue,
                              youtube: projectVideo)
        let manifest = staging.appendingPathComponent("manifest.json")
        do {
            try JSONEncoder().encode(project).write(to: manifest, options: .atomic)
        } catch {
            try? fm.removeItem(at: staging)
            fail("프로젝트 정보를 저장할 수 없어요.")
            return
        }
        pendingDirectory = staging
        let token = begin(.savingProject, message: "프로젝트 저장 중")
        runWorker(executable: python, arguments: [worker.path, "save", "--manifest", manifest.path,
                   "--source", input.path, "--stems", (outputDirectory ?? staging).path,
                   "--destination", destination.path], token: token) { [weak self] error in
            guard let self else { return }
            try? self.fm.removeItem(at: staging)
            self.pendingDirectory = nil
            if let error { self.fail(error) } else { self.finish() }
        }
    }

    func chooseProject() {
        guard work == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "FretFlow 프로젝트 열기"
        panel.allowedContentTypes = [Self.projectType]
        if panel.runModal() == .OK, let url = panel.url { openProject(url) }
    }

    func openProject(_ url: URL) {
        guard work == nil, let worker = projectWorker(), let folder = makeTemporaryDirectory() else { return }
        pendingDirectory = folder
        let token = begin(.openingProject, message: "프로젝트 여는 중")
        runWorker(executable: python, arguments: [worker.path, "open", "--source", url.path,
                  "--destination", folder.path], token: token) { [weak self] error in
            guard let self else { return }
            self.pendingDirectory = nil
            if let error {
                try? self.fm.removeItem(at: folder)
                self.fail(error)
                return
            }
            do {
                try self.restoreProject(from: folder)
                self.finish()
            } catch {
                try? self.fm.removeItem(at: folder)
                self.fail("프로젝트에 저장된 악보나 오디오를 읽을 수 없어요.")
            }
        }
    }

    private func projectWorker() -> URL? {
        guard fm.isExecutableFile(atPath: python.path), let worker = resource("project_archive.py") else {
            fail("프로젝트를 열거나 저장하려면 먼저 분리 엔진을 설치하세요.")
            return nil
        }
        return worker
    }

    private func restoreProject(from folder: URL) throws {
        let invalid = CocoaError(.fileReadCorruptFile)
        let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        let project = try JSONDecoder().decode(Project.self, from: data)
        let original = folder.appendingPathComponent("source.wav")
        let file = try AVAudioFile(forReading: original)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        guard seconds.isFinite, seconds > 0, seconds <= Self.maximumSeconds,
              abs(seconds - project.duration) < 1, [0.5, 0.75, 1].contains(project.speed),
              project.playhead.isFinite else { throw invalid }
        let stemFolder = folder.appendingPathComponent("stems", isDirectory: true)
        try fm.createDirectory(at: stemFolder, withIntermediateDirectories: false)
        for id in project.tracks {
            let name = id + ".wav"
            try fm.moveItem(at: folder.appendingPathComponent(name), to: stemFolder.appendingPathComponent(name))
        }
        let restored = availableTracks(in: stemFolder, includeCombined: true)
        let expected = Set(project.tracks)
        guard Set(restored.map(\.id)) == expected, project.selectedTracks.isSubset(of: expected) else { throw invalid }
        var validScores = [String: TabScore]()
        for (id, var score) in project.scores {
            guard let instrument = restored.first(where: { $0.id == id })?.stem.tabInstrument,
                  score.isValid(for: instrument, audioDuration: seconds) else { throw invalid }
            score.sortNotes()
            validScores[id] = score
        }
        discardResults()
        discardImported()
        importedDirectory = folder
        outputDirectory = stemFolder
        input = original
        inputTitle = String(project.title.prefix(180))
        duration = seconds
        tracks = restored
        scores = validScores
        selectedTracks = project.selectedTracks
        activeTab = project.activeTab.flatMap { validScores[$0] != nil ? $0 : nil }
        playOriginal = project.playOriginal
        playhead = min(seconds, max(0, project.playhead))
        speed = project.speed
        mode = project.mode.flatMap(Mode.init(rawValue:)) ?? .detailed
        projectVideo = project.youtube
    }

    func select(_ url: URL) {
        guard work == nil, url.isFileURL else { return }
        pausePlayback()
        let token = begin(.opening, message: "음원 확인 중")
        let asset = AVURLAsset(url: url)
        task = Task { [weak self] in
            do {
                let seconds = try await asset.load(.duration).seconds
                let audio = try await asset.loadTracks(withMediaType: .audio)
                guard let self, self.job == token else { return }
                guard seconds.isFinite, seconds > 0, !audio.isEmpty else {
                    self.fail("읽을 수 있는 오디오 트랙이 없어요.")
                    return
                }
                guard seconds <= Self.maximumSeconds else {
                    self.fail("길이가 8분 이하인 오디오 파일을 선택하세요.")
                    return
                }
                self.discardResults()
                self.discardImported()
                self.input = url
                self.inputTitle = url.lastPathComponent
                self.duration = seconds
                self.playhead = 0
                self.playOriginal = true
                self.finish()
            } catch {
                guard let self, self.job == token else { return }
                self.fail("오디오 파일을 열 수 없어요. WAV, MP3, M4A 또는 FLAC 파일을 확인하세요.")
            }
        }
    }

    func importYouTube(_ link: String) {
        guard work == nil, engineReady else { return }
        guard let worker = resource("separate_audio.py"), let folder = makeTemporaryDirectory() else { return }
        pausePlayback()
        pendingDirectory = folder
        let token = begin(.importing, message: "YouTube 링크 확인 중")
        runWorker(executable: python, arguments: [worker.path, "--youtube", link, "--output", folder.path],
                  token: token) { [weak self] problem in
            guard let self else { return }
            self.pendingDirectory = nil
            let source = folder.appendingPathComponent("source.wav")
            guard problem == nil, let file = try? AVAudioFile(forReading: source), file.length > 0 else {
                try? self.fm.removeItem(at: folder)
                self.fail(problem ?? "받은 음원을 열 수 없어요.")
                return
            }
            self.discardResults()
            self.discardImported()
            self.importedDirectory = folder
            self.input = source
            let title = try? String(contentsOf: folder.appendingPathComponent("title.txt"), encoding: .utf8)
            self.inputTitle = title.flatMap { $0.isEmpty ? nil : $0 } ?? "YouTube 음원"
            self.duration = Double(file.length) / file.fileFormat.sampleRate
            self.playhead = 0
            self.playOriginal = true
            self.finish()
        }
    }

    func installEngine() {
        guard work == nil else { return }
        guard let setup = resource("setup-separation.sh") else {
            fail("분리 엔진 설치 파일을 찾을 수 없어요.")
            return
        }
        let token = begin(.installing, message: "분리 모델과 실행 환경 설치 중")
        engineRecoveryAvailable = false
        runWorker(executable: URL(fileURLWithPath: "/bin/bash"), arguments: [setup.path], token: token) { [weak self] result in
            guard let self else { return }
            self.refreshEngine()
            if let result { self.fail(result) }
            else if self.engineReady { self.finish() }
            else { self.fail("설치가 끝났지만 실행 환경을 확인할 수 없어요.") }
        }
    }

    func separate() {
        guard work == nil, let input, duration != nil else { return }
        refreshEngine()
        guard engineReady else { fail("먼저 분리 엔진을 설치하세요."); return }
        guard let worker = resource("separate_audio.py") else {
            fail("음원 분리 실행 파일을 찾을 수 없어요.")
            return
        }
        guard let destination = makeTemporaryDirectory() else { return }
        pausePlayback()
        pendingDirectory = destination
        let token = begin(.separating, message: "음원 분리 준비 중")
        let arguments = [worker.path, "--input", input.path, "--output", destination.path, "--mode", mode.rawValue]
        runWorker(executable: python, arguments: arguments, token: token) { [weak self] result in
            guard let self else { return }
            self.pendingDirectory = nil
            if let result {
                try? self.fm.removeItem(at: destination)
                self.engineRecoveryAvailable = true
                self.fail(result)
                return
            }
            if let runtime = self.studioRuntime, let studio = self.studioDirectory {
                let base = self.mode == .fast ? "guitar" : "electric-guitar"
                let source = destination.appendingPathComponent(base + ".wav")
                let firstPart = destination.appendingPathComponent(base + "-1.wav")
                if self.fm.fileExists(atPath: source.path), !self.fm.fileExists(atPath: firstPart.path) {
                    self.pendingDirectory = destination
                    let secondToken = self.begin(.separating, message: "기타 스테레오 위치 확인 중")
                    let entry = studio.appendingPathComponent("dist/transcribe-local.mjs")
                    self.runWorker(executable: runtime, arguments: [entry.path, "--split", source.path,
                        firstPart.path,
                        destination.appendingPathComponent(base + "-2.wav").path], token: secondToken) { [weak self] _ in
                        self?.completeSeparation(in: destination)
                    }
                    return
                }
            }
            self.completeSeparation(in: destination)
        }
    }

    private func completeSeparation(in destination: URL) {
        pendingDirectory = nil
        let available = availableTracks(in: destination)
        guard !available.isEmpty else {
            try? fm.removeItem(at: destination)
            fail("확실하게 감지된 악기가 없어요.")
            return
        }
        discardResults()
        outputDirectory = destination
        tracks = available
        let identifiers = Set(available.map(\.id))
        selectedTracks = identifiers.filter { id in
            !identifiers.contains(id + "-1") || !identifiers.contains(id + "-2")
        }
        playOriginal = false
        playhead = 0
        finish()
    }

    func transcribeOriginal(as instrument: TabInstrument) {
        guard work == nil, tracks.isEmpty, let input, let folder = makeTemporaryDirectory() else { return }
        let stem: SeparationStem = instrument == .guitar ? .guitar : .bass
        let target = folder.appendingPathComponent(stem.rawValue + ".wav")
        pendingDirectory = folder
        let token = begin(.transcribing, message: "원본에서 \(stem.title) 타브 준비 중")
        // 별도 분리 없이도 프로젝트에 일반 악기 트랙과 동일한 형식으로 저장한다.
        let arguments = ["ffmpeg", "-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe",
                         "-i", input.path, "-map", "0:a:0", "-map_metadata", "-1",
                         "-t", String(TabTranscriber.maximumSeconds), "-ar", "44100", "-ac", "2",
                         "-c:a", "pcm_s16le", target.path]
        runWorker(executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: arguments, token: token) { [weak self] error in
            guard let self else { return }
            self.pendingDirectory = nil
            guard error == nil, let track = self.availableTracks(in: folder).first else {
                try? self.fm.removeItem(at: folder)
                self.fail("원본 음원을 준비할 수 없어요. 파일과 FFmpeg 설치를 확인하세요.")
                return
            }
            self.outputDirectory = folder
            self.tracks = [track]
            self.selectedTracks = [track.id]
            self.finish()
            self.transcribe(track, originalIsStem: true)
        }
    }

    private func availableTracks(in folder: URL, includeCombined: Bool = false) -> [Track] {
        SeparationStem.allCases.flatMap { stem -> [Track] in
            let variants: [Int?]
            switch stem {
            case .electricGuitar: variants = [nil, 1, 2, 3]
            case .guitar: variants = [nil, 1, 2]
            default: variants = [nil]
            }
            let hasSplitPair = [1, 2].allSatisfy { part in
                fm.fileExists(atPath: folder.appendingPathComponent(stem.rawValue + "-\(part).wav").path)
            }
            let hasCombined = fm.fileExists(atPath: folder.appendingPathComponent(stem.rawValue + ".wav").path)
            let visible = includeCombined || hasSplitPair || !hasCombined ? variants : [nil]
            return visible.compactMap { part in
                let id = stem.rawValue + (part.map { "-\($0)" } ?? "")
                let url = folder.appendingPathComponent(id + ".wav")
                guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
                return Track(id: id, stem: stem, url: url, part: part)
            }
        }
    }

    func transcribe(_ track: Track, regenerate: Bool = false, originalIsStem: Bool = false) {
        guard work == nil, let instrument = track.stem.tabInstrument else { return }
        error = nil
        if !regenerate, scores[track.id] != nil { activeTab = track.id; return }
        if let runtime = studioRuntime, let studio = studioDirectory {
            transcribeLocally(track, instrument: instrument, runtime: runtime, studio: studio, originalIsStem: originalIsStem)
            return
        }
        let token = begin(.transcribing, message: "\(track.title) 음표 분석 중")
        activeTab = nil
        let updates: @MainActor @Sendable (Double) -> Void = { [weak self] value in
            guard let self, self.job == token else { return }
            self.progress = value
        }
        let complete: @MainActor @Sendable (Result<(TabScore, TabBeat?), Error>) -> Void = { [weak self] outcome in
            guard let self, self.job == token else { return }
            switch outcome {
            case .success(let (score, reference)):
                self.referenceBeat = reference
                self.scores[track.id] = score
                self.activeTab = track.id
                self.finish()
            case .failure(let error):
                self.fail("타브를 만들 수 없어요. \(error.localizedDescription)")
            }
        }
        let cachedBeat = referenceBeat
        let original = input
        task = Task.detached(priority: .userInitiated) {
            do {
                let (samples, rate) = try Self.readMono(track.url)
                var lastProgress = -1
                let result = try TabTranscriber.transcribe(
                    samples: samples, sampleRate: rate, instrument: instrument,
                    progress: { value in
                        let step = Int((value * 100).rounded(.down))
                        guard step != lastProgress else { return }
                        lastProgress = step
                        DispatchQueue.main.async { updates(value) }
                    },
                    isCancelled: { Task.isCancelled }
                )
                let reference: TabBeat?
                if let cachedBeat {
                    reference = cachedBeat
                } else if let original, let (originalSamples, originalRate) = try? Self.readMono(original) {
                    reference = TabBeat.estimate(samples: originalSamples, sampleRate: originalRate)
                } else {
                    reference = nil
                }
                try Task.checkCancellation()
                await complete(.success((TabScore(transcription: result, referenceBeat: reference), reference)))
            } catch {
                await complete(.failure(error))
            }
        }
    }

    private var studioRuntime: URL? {
        guard let runtime = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("FretFlowRuntime"),
              fm.isExecutableFile(atPath: runtime.path) else { return nil }
        return runtime
    }

    private var studioDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Studio", isDirectory: true)
    }

    private func transcribeLocally(_ track: Track, instrument: TabInstrument, runtime: URL, studio: URL, originalIsStem: Bool) {
        guard let folder = makeTemporaryDirectory() else { return }
        pendingDirectory = folder
        let output = folder.appendingPathComponent("score.json")
        var arguments = [studio.appendingPathComponent("dist/transcribe-local.mjs").path]
        if instrument == .bass { arguments.append("--bass") }
        arguments += [track.url.path, originalIsStem ? track.url.path : (input ?? track.url).path, output.path]
        if let score = scores[track.id], !score.tempoDetected {
            arguments += [String(score.bpm), String(score.offset)]
        }
        let token = begin(.transcribing, message: "\(track.title) 음표 분석 중")
        activeTab = nil
        runWorker(executable: runtime, arguments: arguments, token: token) { [weak self] error in
            guard let self else { return }
            defer {
                try? self.fm.removeItem(at: folder)
                self.pendingDirectory = nil
            }
            if let error {
                self.fail("타브를 만들 수 없어요. " + error)
                return
            }
            do {
                var score = try JSONDecoder().decode(TabScore.self, from: Data(contentsOf: output))
                guard score.isValid(for: instrument, audioDuration: self.duration ?? score.duration) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                if let prior = self.scores[track.id] { score.beatsPerBar = prior.beatsPerBar }
                self.scores[track.id] = score
                self.activeTab = track.id
                self.finish()
            } catch {
                self.fail("만든 \(track.title) 타브를 읽을 수 없어요.")
            }
        }
    }

    func openLocalStudio() {
        if let studioProcess, studioProcess.isRunning {
            if let studioURL { NSWorkspace.shared.open(studioURL) }
            return
        }
        guard let runtime = studioRuntime, let studio = studioDirectory else {
            NSWorkspace.shared.open(URL(string: "https://fretflow-web.vercel.app/")!)
            return
        }
        let server = Process()
        let pipe = Pipe()
        server.executableURL = runtime
        server.arguments = [studio.appendingPathComponent("serve.mjs").path]
        server.currentDirectoryURL = studio
        var environment = ProcessInfo.processInfo.environment
        environment["FRETFLOW_WEB_PORT"] = "0"
        server.environment = environment
        server.standardOutput = pipe
        server.standardError = FileHandle.nullDevice
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            handle.readabilityHandler = nil
            let address = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let port = address?["port"] as? Int
            DispatchQueue.main.async { [weak self] in
                guard let self, let port, let url = URL(string: "http://127.0.0.1:\(port)") else { return }
                self.studioURL = url
                NSWorkspace.shared.open(url)
            }
        }
        do {
            try server.run()
            studioProcess = server
            try? pipe.fileHandleForWriting.close()
        } catch {
            reader.readabilityHandler = nil
            self.error = "로컬 악보 작업판을 열 수 없어요."
        }
    }

    func selectSource(original: Bool) {
        guard original != playOriginal else { return }
        let resume = isPlaying
        pausePlayback()
        if let beforeSolo { selectedTracks = beforeSolo.selected }
        beforeSolo = nil
        soloTrack = nil
        playOriginal = original
        if resume && canPlay { togglePlayback() }
    }

    func setSelected(_ id: String, selected: Bool) {
        let resume = isPlaying
        beforeSolo = nil
        soloTrack = nil
        playOriginal = false
        if resume && isPlaying { pausePlayback() }
        if selected {
            if let track = tracks.first(where: { $0.id == id }), track.stem.tabInstrument == .guitar {
                if track.part == nil {
                    selectedTracks.subtract(tracks.filter { $0.stem == track.stem && $0.part != nil }.map(\.id))
                } else {
                    selectedTracks.remove(track.stem.rawValue)
                }
            }
            selectedTracks.insert(id)
        } else {
            selectedTracks.remove(id)
        }
        if resume { togglePlayback() }
    }

    func solo(_ id: String, start: Bool = false) {
        let resume = isPlaying
        pausePlayback()
        if soloTrack == id, let previous = beforeSolo {
            selectedTracks = previous.selected
            playOriginal = previous.original
            beforeSolo = nil
            soloTrack = nil
        } else {
            if beforeSolo == nil { beforeSolo = (selectedTracks, playOriginal) }
            soloTrack = id
            selectedTracks = [id]
            playOriginal = false
        }
        if resume || (start && soloTrack != nil) { togglePlayback() }
    }

    func switchTab(_ id: String) {
        guard work == nil, id != activeTab, scores[id] != nil else { return }
        if soloTrack != nil, soloTrack == activeTab { solo(id) }
        activeTab = id
    }

    var canPlay: Bool { playOriginal ? input != nil : !selectedTracks.isEmpty }

    func togglePlayback() {
        if isPlaying { pausePlayback(); return }
        guard canPlay, let duration else { return }
        let urls = playOriginal ? [input].compactMap { $0 } : tracks.filter { selectedTracks.contains($0.id) }.map(\.url)
        if playhead >= duration - 0.03 { playhead = 0 }
        do {
            players = try urls.map { try AVAudioPlayer(contentsOf: $0) }
            guard let clock = players.first else { return }
            for player in players {
                player.enableRate = true
                player.rate = Float(speed)
                player.volume = 1 / Float(players.count).squareRoot()
                player.currentTime = min(playhead, player.duration)
                _ = player.prepareToPlay()
            }
            clock.delegate = self
            let synchronizedStart = clock.deviceCurrentTime + 0.07
            for player in players {
                guard player.play(atTime: synchronizedStart) else { throw CocoaError(.fileReadUnknown) }
            }
            isPlaying = true
            playerTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let player = self.players.first, player.isPlaying else { return }
                    self.playhead = player.currentTime
                }
            }
        } catch {
            pausePlayback()
            self.error = "선택한 음원을 재생할 수 없어요."
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identifier = ObjectIdentifier(player)
        DispatchQueue.main.async { [weak self] in
            guard let self, let current = self.players.first, ObjectIdentifier(current) == identifier,
                  !current.isPlaying else { return }
            self.pausePlayback()
            if flag { self.playhead = self.duration ?? 0 }
        }
    }

    func pausePlayback() {
        playerTimer?.invalidate()
        playerTimer = nil
        for player in players { player.stop() }
        players.removeAll()
        isPlaying = false
    }

    func seek(_ seconds: Double) {
        let resume = isPlaying
        pausePlayback()
        playhead = min(duration ?? 0, max(0, seconds))
        if resume && playhead < (duration ?? 0) - 0.01 { togglePlayback() }
    }

    func exportSelectedTracks() {
        let selection = tracks.filter { selectedTracks.contains($0.id) }
        guard !selection.isEmpty else { return }
        if selection.count == 1, let track = selection.first {
            save(name: exportBase(track.id) + ".wav", type: .wav) { destination in
                try Data(contentsOf: track.url, options: .mappedIfSafe).write(to: destination, options: .atomic)
            }
            return
        }
        let panel = NSOpenPanel()
        panel.title = "트랙을 저장할 폴더 선택"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let folder = parent.appendingPathComponent(exportBase("tracks") + "-" + UUID().uuidString.prefix(6), isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            do {
                for track in selection {
                    try fm.copyItem(at: track.url, to: folder.appendingPathComponent(track.id + ".wav"))
                }
            } catch {
                try? fm.removeItem(at: folder)
                throw error
            }
        } catch {
            self.error = "선택한 트랙을 저장할 수 없어요. \(error.localizedDescription)"
        }
    }

    func updateScore(_ score: TabScore, for track: String) {
        scores[track] = score
    }

    func closeTab() {
        activeTab = nil
    }

    func exportTabPDF(_ id: String) {
        guard let score = scores[id], let track = tracks.first(where: { $0.id == id }) else { return }
        let title = importedDirectory == nil ? input?.deletingPathExtension().lastPathComponent : inputTitle
        save(name: exportBase(id) + "-tab.pdf", type: .pdf) { destination in
            let pdf = try TabPDF.render(score: score, title: title ?? "FretFlow", track: track.title)
            try pdf.write(to: destination, options: .atomic)
        }
    }

    func exportTab(_ id: String) {
        guard let score = scores[id] else { return }
        save(name: exportBase(id) + "-tab.json", type: .json) { destination in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(score).write(to: destination, options: .atomic)
        }
    }

    func importTab(_ id: String) {
        guard let score = scores[id] else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
            var imported = try JSONDecoder().decode(TabScore.self, from: data)
            guard imported.isValid(for: score.instrument, audioDuration: score.duration) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            imported.sortNotes()
            scores[id] = imported
        } catch {
            self.error = "이 트랙에 맞는 타브 파일을 열 수 없어요."
        }
    }

    func cancel() {
        guard work != nil else { return }
        if let process {
            guard !cancelProcess else { return }
            cancelProcess = true
            progress = nil
            message = "취소 중"
            if process.isRunning { process.terminate() }
        } else {
            job = UUID()
            task?.cancel()
            finish()
        }
    }

    func shutdown() {
        job = UUID()
        task?.cancel()
        if let process, process.isRunning { process.terminate() }
        if let studioProcess, studioProcess.isRunning { studioProcess.terminate() }
        discardResults()
        discardImported()
        if let pendingDirectory { try? fm.removeItem(at: pendingDirectory) }
    }

    private func begin(_ work: Work, message: String) -> UUID {
        job = UUID()
        error = nil
        self.work = work
        self.message = message
        progress = nil
        cancelProcess = false
        return job
    }

    private func finish() {
        progress = nil
        message = ""
        work = nil
        process = nil
        task = nil
        cancelProcess = false
    }

    private func fail(_ message: String) {
        finish()
        error = message
    }

    private func discardResults() {
        pausePlayback()
        tracks.removeAll()
        scores.removeAll()
        referenceBeat = nil
        selectedTracks.removeAll()
        beforeSolo = nil
        soloTrack = nil
        activeTab = nil
        if let outputDirectory { try? fm.removeItem(at: outputDirectory) }
        outputDirectory = nil
    }

    private func discardImported() {
        projectVideo = nil
        if let importedDirectory { try? fm.removeItem(at: importedDirectory) }
        importedDirectory = nil
    }

    private func makeTemporaryDirectory() -> URL? {
        let url = fm.temporaryDirectory.appendingPathComponent("FretFlow-\(UUID().uuidString)", isDirectory: true)
        do { try fm.createDirectory(at: url, withIntermediateDirectories: false); return url }
        catch { fail("임시 폴더를 만들 수 없어요. \(error.localizedDescription)"); return nil }
    }

    private func exportBase(_ id: String) -> String {
        (input?.deletingPathExtension().lastPathComponent ?? "FretFlow") + "-" + id
    }

    private func save(name: String, type: UTType, writer: (URL) throws -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try writer(url) }
        catch { self.error = "파일을 저장할 수 없어요. \(error.localizedDescription)" }
    }

    private struct WorkerEvent: Decodable {
        let type: String
        let progress: Double?
        let message: String?
    }

    private func runWorker(executable: URL, arguments: [String], token: UUID, complete: @escaping (String?) -> Void) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (environment["PATH"] ?? "")
        process.environment = environment
        do { try process.run(); self.process = process }
        catch { complete("실행을 시작할 수 없어요. \(error.localizedDescription)"); return }
        try? pipe.fileHandleForWriting.close()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var buffered = Data()
            var details = ""
            var workerError: String?
            while true {
                let next = pipe.fileHandleForReading.availableData
                if next.isEmpty { break }
                buffered.append(next)
                while let newline = buffered.firstIndex(of: 10) {
                    let line = Data(buffered[..<newline])
                    buffered.removeSubrange(...newline)
                    if let event = try? JSONDecoder().decode(WorkerEvent.self, from: line) {
                        if event.type == "error" { workerError = event.message }
                        if event.type == "progress" {
                            DispatchQueue.main.async { [weak self] in
                                guard let self, self.job == token, !self.cancelProcess else { return }
                                if let value = event.progress, value.isFinite {
                                    self.progress = min(1, max(0, value))
                                }
                                if let message = event.message { self.message = message }
                            }
                        }
                    } else if let line = String(data: line, encoding: .utf8), !line.isEmpty {
                        details = line
                    }
                }
                if buffered.count > 64_000 { buffered.removeAll(keepingCapacity: true) }
            }
            process.waitUntilExit()
            let problem = workerError ?? String(details.prefix(500))
            DispatchQueue.main.async { [weak self] in
                guard let self, self.job == token else { return }
                if self.cancelProcess {
                    if let folder = self.pendingDirectory { try? self.fm.removeItem(at: folder) }
                    self.pendingDirectory = nil
                    self.finish()
                } else if process.terminationStatus == 0 {
                    complete(nil)
                } else {
                    complete(problem.isEmpty ? "작업에 실패했어요. 실행 환경을 확인하고 다시 시도하세요." : problem)
                }
            }
        }
    }

    nonisolated private static func readMono(_ url: URL) throws -> ([Float], Int) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let maximum = AVAudioFramePosition((maximumSeconds + 0.05) * format.sampleRate)
        guard file.length > 0, file.length <= maximum,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var mono = [Float]()
        mono.reserveCapacity(Int(file.length))
        let count = Int(format.channelCount)
        guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
        while file.framePosition < file.length {
            try Task.checkCancellation()
            try file.read(into: buffer)
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { break }
            guard let channels = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
            if count == 1 {
                mono.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: frames))
            } else {
                for frame in 0..<frames {
                    var sum: Float = 0
                    for channel in 0..<count { sum += channels[channel][frame] }
                    mono.append(sum / Float(count))
                }
            }
        }
        return (mono, Int(format.sampleRate.rounded()))
    }
}
