import Foundation
import Network
import FretCore

struct NetworkEvent: Identifiable {
    let id = UUID()
    let time = Date()
    let direction: String
    let detail: String
}

/// All callbacks and mutable state use the main queue. Only one audio window is in flight.
final class TCPClient {
    var onState: ((Bool, String) -> Void)?
    var onResponse: ((ServerResponse, Double, Int) -> Void)?
    var onEvent: ((String, String) -> Void)?
    private var connection: NWConnection?
    private var decoder = FrameDecoder()
    private var pending: (sequence: UInt32, start: UInt64)?
    private(set) var sequence: UInt32 = 0
    private var timeout: DispatchWorkItem?
    private(set) var ready = false
    private(set) var sentBytes = 0
    private(set) var receivedBytes = 0
    private(set) var completed = 0
    private(set) var skipped = 0

    func connect(port: UInt16) {
        disconnect()
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        self.connection = connection
        decoder = FrameDecoder()
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .ready:
                self.ready = true
                self.onState?(true, "127.0.0.1:\(port)")
                self.onEvent?("TCP", "연결됨 · 127.0.0.1:\(port)")
                self.receive(connection)
            case .failed(let error): self.fail("TCP 연결 실패: \(error.localizedDescription)")
            case .waiting(let error): self.fail("서버에 연결할 수 없어요: \(error.localizedDescription)")
            default: break
            }
        }
        connection.start(queue: .main)
    }

    @discardableResult func send(samples: [Float], sampleRate: Int) -> UInt32? {
        guard ready, let connection else { return nil }
        guard pending == nil else { skipped += 1; return nil }
        sequence &+= 1
        let frame = Wire.audio(sequence: sequence, sampleRate: sampleRate, samples: samples)
        pending = (sequence, DispatchTime.now().uptimeNanoseconds)
        sentBytes += frame.count
        onEvent?("OUT", "#\(sequence) · PCM \(samples.count) samples · \(frame.count) B")
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if let error { self?.fail("전송 실패: \(error.localizedDescription)") }
        })
        let item = DispatchWorkItem { [weak self] in self?.fail("분석 서버 응답이 4초 동안 없어요. 서버를 다시 연결해 주세요.") }
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
        return sequence
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self, weak connection] data, _, complete, error in
            guard let self, let connection, self.connection === connection else { return }
            do {
                if let data {
                    self.receivedBytes += data.count
                    for body in try self.decoder.append(data) {
                        let response = try JSONDecoder().decode(ServerResponse.self, from: body)
                        guard let pending = self.pending, response.sequence == pending.sequence else { throw WireError.malformed }
                        let latency = Double(DispatchTime.now().uptimeNanoseconds - pending.start) / 1_000_000
                        self.pending = nil; self.timeout?.cancel(); self.timeout = nil
                        self.completed += 1
                        self.onEvent?("IN", "#\(response.sequence) · \(response.analysis?.chord ?? "—") · \(String(format: "%.1f", latency)) ms")
                        self.onResponse?(response, latency, body.count + 4)
                    }
                }
            } catch { self.fail("서버 응답을 읽지 못했어요: \(error.localizedDescription)"); return }
            if complete || error != nil { self.fail("분석 서버와 연결이 끊어졌어요.") }
            else { self.receive(connection) }
        }
    }

    private func fail(_ message: String) {
        disconnect()
        onState?(false, message)
        onEvent?("ERR", message)
    }

    func disconnect() {
        timeout?.cancel(); timeout = nil; pending = nil
        ready = false
        connection?.stateUpdateHandler = nil
        connection?.cancel(); connection = nil
    }
}
