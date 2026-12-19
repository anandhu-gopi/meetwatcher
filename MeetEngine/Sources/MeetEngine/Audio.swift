@preconcurrency import AVFoundation
import Foundation
import os

public struct MicrophoneRefused: LocalizedError {
    public var errorDescription: String? { "The microphone is off for this app. Turn it on in Settings." }
}

/// Turns whatever the mic or a file gives into 16 kHz mono and appends it to the file.
final class Writer {
    private let out: FileHandle
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private let level: @Sendable (Float) -> Void
    private var converter: AVAudioConverter?

    init(_ file: URL, level: @escaping @Sendable (Float) -> Void) throws {
        out = try FileHandle(forWritingTo: file)
        try out.seekToEnd()
        self.level = level
    }
    deinit { try? out.close() }

    func write(_ buffer: AVAudioPCMBuffer) {
        // Headphones can change the rate in the middle of a meeting.
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        let room = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / buffer.format.sampleRate) + 64
        guard let converter, let to = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let from = buffer
        converter.convert(to: to, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : from
        }
        guard to.frameLength > 0, let p = to.int16ChannelData?[0] else { return }
        let samples = UnsafeBufferPointer(start: p, count: Int(to.frameLength))
        try? out.write(contentsOf: Data(buffer: samples))
        // Quiet room is about -55 dB, a voice next to the phone about -20.
        level(max(0, min(1, (decibels(samples.map { Float($0) / 32768 }[...]) + 55) / 45)))
    }
}

public final class Microphone: AudioSource, @unchecked Sendable {   // only touched on `queue`
    private let queue = DispatchQueue(label: "microphone"), log = Logger(subsystem: "app.meetwatcher", category: "mic")
    private var engine: AVAudioEngine?, job: (file: URL, level: @Sendable (Float) -> Void)?
    private var watch: DispatchSourceTimer?, size = 0, quietFor = 0

    public init() {}

    public func start(into file: URL, level: @escaping @Sendable (Float) -> Void) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw MicrophoneRefused() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                job = (file, level)
                do { try listen(); keepAlive(); done.resume() } catch { quiet(); done.resume(throwing: error) }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { done in queue.async { [self] in quiet(); done.resume() } }
    }

    private func listen() throws {
        guard let job else { return }
        close()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try? session.setPrefersNoInterruptionsFromSystemAlerts(true)     // a call that only rings does not cut the recording
        try session.setActive(true)
        #endif
        // A new engine each time: an old one remembers the rate of the old mic, and then installing the tap crashes the app.
        let fresh = AVAudioEngine(), format = fresh.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        let writer = try Writer(job.file, level: job.level)
        fresh.inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in writer.write(buffer) }
        fresh.prepare()
        try fresh.start()
        engine = fresh
    }

    /// A phone call, a headset or another app can stop the mic. Whatever the reason, start it again once no sound arrives:
    /// the mic gives samples even in a silent room. During a call this fails and is tried again every second.
    private func keepAlive() {
        size = 0
        quietFor = 0
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, let job else { return }
            let now = (try? FileManager.default.attributesOfItem(atPath: job.file.path)[.size] as? Int) ?? 0
            quietFor = now > size ? 0 : quietFor + 1
            size = now
            guard quietFor >= 2 || engine?.isRunning != true else { return }
            log.notice("no sound, starting the mic again")
            do { try listen(); quietFor = 0 } catch { log.error("mic: \(error)") }
        }
        timer.resume()
        watch = timer
    }

    private func close() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func quiet() {
        job = nil
        watch?.cancel()
        watch = nil
        close()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

/// Plays a recording into the engine as if it were the mic, for tests and for the simulator.
public actor Recording: AudioSource {
    private let source: URL, speed: Double
    private var playing: Task<Void, Error>?

    public init(_ source: URL, speed: Double = 1) { self.source = source; self.speed = speed }

    public func start(into file: URL, level: @escaping @Sendable (Float) -> Void) async throws {
        playing = Task.detached { [source, speed] in
            let audio = try AVAudioFile(forReading: source), writer = try Writer(file, level: level)
            let part = AVAudioFrameCount(audio.processingFormat.sampleRate / 10)
            while audio.framePosition < audio.length {
                let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: part)!
                try audio.read(into: buffer, frameCount: part)
                writer.write(buffer)
                try await Task.sleep(for: .seconds(0.1 / speed))
            }
        }
    }
    public func stop() async { playing?.cancel(); _ = await playing?.result }
    public func finished() async { _ = await playing?.result }
}
