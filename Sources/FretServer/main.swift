import Foundation
import Network
import FretCore
import Darwin

final class Session {
    let connection: NWConnection
    let queue: DispatchQueue
    var decoder = FrameDecoder()
    var onClose: (() -> Void)?
    let detector = ChordDetector()

    init(_ connection: NWConnection, queue: DispatchQueue) { self.connection = connection; self.queue = queue }
    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close() }
            if case .cancelled = state { self?.onClose?() }
        }
        connection.start(queue: queue)
        receive()
    }
    func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            do {
                if let data { for body in try self.decoder.append(data) { try self.process(body) } }
            } catch {
                self.close()
                return
            }
            if complete || error != nil { self.close() } else { self.receive() }
        }
    }
    func process(_ body: Data) throws {
        let audio = try Wire.decodeAudio(body)
        let start = DispatchTime.now().uptimeNanoseconds
        let result = detector.analyze(samples: audio.samples, sampleRate: audio.sampleRate)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        let response = ServerResponse(sequence: audio.sequence, analysis: result, processingMs: elapsed, receivedBytes: body.count + 4)
        let encoded = try JSONEncoder().encode(response)
        connection.send(content: Wire.frame(encoded), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.close() }
        })
    }
    func close() { connection.cancel(); onClose?() }
}

let queue = DispatchQueue(label: "fretflow.server")
let arguments = CommandLine.arguments
func argument(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}
let requestedPort = UInt16(argument("--port") ?? "0") ?? 0
let parameters = NWParameters.tcp
// This backend is local-only. Audio never leaves this Mac.
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: requestedPort) ?? .any)
var sessions = [UUID: Session]()
do {
    let listener = try NWListener(using: parameters)
    listener.newConnectionHandler = { connection in
        guard sessions.count < 8 else { connection.cancel(); return }
        let id = UUID()
        let session = Session(connection, queue: queue)
        sessions[id] = session
        session.onClose = { sessions.removeValue(forKey: id) }
        session.start()
    }
    listener.stateUpdateHandler = { state in
        switch state {
        case .ready:
            print("READY \(listener.port!.rawValue)")
            fflush(stdout)
        case .failed(let error):
            fputs("Backend failed: \(error)\n", stderr)
            exit(1)
        default: break
        }
    }
    listener.start(queue: queue)
    // Exit if the owning app crashes; do not leave an orphan listener behind.
    var parentWatch: DispatchSourceTimer?
    if let parent = argument("--parent").flatMap(Int32.init) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { if getppid() != parent { exit(0) } }
        timer.resume(); parentWatch = timer
    }
    withExtendedLifetime((listener, parentWatch)) { dispatchMain() }
} catch {
    fputs("Could not start backend: \(error)\n", stderr)
    exit(1)
}
