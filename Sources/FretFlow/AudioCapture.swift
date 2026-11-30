import AVFoundation
import Foundation
import FretCore

final class AudioCapture {
    var onWindow: (([Float]) -> Void)?
    var onMeter: ((Double, [Float]) -> Void)?
    var onPitch: ((Double?) -> Void)?
    private let queue = DispatchQueue(label: "fretflow.audio", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var windows: LiveAudioWindows?
    private var generation = UUID()

    func start(forTuner: Bool = false) throws {
        stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "FretFlow", code: 1, userInfo: [NSLocalizedDescriptionKey: "사용 가능한 마이크가 없어요. 시스템 설정에서 입력 장치를 확인해 주세요."])
        }
        let token = generation
        let windowSamples = forTuner ? GuitarPitchDetector.windowSamples : LiveAudioWindows.sampleCount
        queue.sync { windows = LiveAudioWindows(inputRate: format.sampleRate, sampleCount: windowSamples) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, let channels = buffer.floatChannelData else { return }
            // Copy the first input channel while AVAudioEngine owns the buffer.
            let samples = Array(UnsafeBufferPointer(start: channels[0], count: Int(buffer.frameLength)))
            self.queue.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.process(samples, forTuner: forTuner, token: token)
            }
        }
        engine.prepare()
        do { try engine.start(); self.engine = engine }
        catch { input.removeTap(onBus: 0); throw error }
    }

    private func process(_ samples: [Float], forTuner: Bool, token: UUID) {
        guard !samples.isEmpty else { return }
        let window = windows?.append(samples)
        if forTuner {
            guard let window else { return }
            let pitch = GuitarPitchDetector().frequency(samples: window, sampleRate: LiveAudioWindows.sampleRate)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.onPitch?(pitch)
            }
            return
        }
        let rms = sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count))
        let waveform = stride(from: 0, to: samples.count, by: max(1, samples.count / 100)).map { samples[$0] }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token else { return }
            if let window { self.onWindow?(window) }
            self.onMeter?(rms, waveform)
        }
    }

    func stop() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        queue.sync {
            generation = UUID()
            windows = nil
        }
    }
}

/// Reference tones are played only on an explicit click and never while recording.
final class ChordPlayer {
    private var player: AVAudioPlayer?
    func play(_ samples: [Float], rate: Int = 22_050) {
        do { player = try AVAudioPlayer(data: Self.waveData(samples, rate: rate)); player?.play() }
        catch { NSLog("Reference playback failed: %@", error.localizedDescription) }
    }
    func stop() { player?.stop(); player = nil }

    static func waveData(_ samples: [Float], rate: Int) -> Data {
        var data = Data()
        func ascii(_ string: String) { data.append(contentsOf: string.utf8) }
        func little<T: FixedWidthInteger>(_ value: T) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        let size = UInt32(samples.count * 2)
        ascii("RIFF"); little(size + 36); ascii("WAVEfmt "); little(UInt32(16))
        little(UInt16(1)); little(UInt16(1)); little(UInt32(rate)); little(UInt32(rate * 2))
        little(UInt16(2)); little(UInt16(16)); ascii("data"); little(size)
        for sample in samples { little(Int16(max(-1, min(1, sample)) * 28_000)) }
        return data
    }
}
