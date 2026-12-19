import AVFoundation
import MeetCore
import Observation

@Observable
final class Player {
    private(set) var time: TimeInterval?   // nil = the player bar is closed
    private(set) var isPlaying = false
    private(set) var isDragging = false    // a finger is on the dots, so `time` follows it and not the sound

    private let engine: any MeetingEngine
    private var audio: AVAudioPlayer?
    private var base: TimeInterval = 0
    private var ticking: Task<Void, Never>?
    private var request = 0
    private var meeting: Meeting?
    private static let part: TimeInterval = 300

    init(engine: any MeetingEngine) { self.engine = engine }

    /// Loads at most five minutes at a time, so a long meeting never sits in memory whole.
    func play(_ meeting: Meeting, from start: TimeInterval, paused: Bool = false) async -> Bool {
        request += 1
        let mine = request
        ticking?.cancel()
        audio?.stop()
        audio = nil
        self.meeting = meeting
        if !isDragging { time = start }       // the bar appears at once, the sound follows
        isPlaying = !paused
        do {
            let pcm = try await engine.audio(meeting.id, from: start, to: min(start + Self.part, meeting.duration))
            let next = try await Self.load(Self.wav(pcm))
            guard mine == request else { return true }   // another line was tapped, or the bar was closed
            audio = next
            base = start
            if isPlaying { resume() }
            return true
        } catch {
            if mine == request { close() }
            return false
        }
    }

    /// Starting up the phone's audio can take over a second the first time, so it must not block the screen.
    @concurrent private nonisolated static func load(_ wav: Data) async throws -> sending AVAudioPlayer {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback)
        try session.setActive(true)
        let player = try AVAudioPlayer(data: wav)
        player.prepareToPlay()
        return player
    }

    func toggle() {
        if isPlaying { audio?.pause(); isPlaying = false } else if audio == nil { isPlaying = true } else { resume() }
    }

    // MARK: Dragging the dots

    func drag(to position: TimeInterval) {
        isDragging = true
        time = position
    }

    func drop() async -> Bool {
        isDragging = false
        guard let time, let meeting else { return true }
        if let audio, time >= base, time < base + audio.duration {
            audio.currentTime = time - base
            return true
        }
        return await play(meeting, from: time, paused: !isPlaying)
    }

    func close() {
        request += 1
        ticking?.cancel()
        audio?.stop()
        audio = nil
        time = nil
        isPlaying = false
        isDragging = false
    }

    private func resume() {
        guard let audio else { return }
        isPlaying = audio.play()
        ticking?.cancel()
        ticking = Task {
            while !Task.isCancelled, audio.isPlaying {
                if !isDragging { time = base + audio.currentTime }
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard !Task.isCancelled else { return }
            isPlaying = false
            // At the end of a part the position is back at 0; after a phone call it is not.
            let end = base + audio.duration
            if audio.currentTime == 0, let meeting, end < meeting.duration - 0.5 { Task { await play(meeting, from: end) } }
        }
    }

    private static func wav(_ pcm: Data) -> Data {
        var out = Data()
        func put(_ text: String) { out += Data(text.utf8) }
        func put<T: FixedWidthInteger>(_ n: T) { withUnsafeBytes(of: n.littleEndian) { out += Data($0) } }
        put("RIFF"); put(UInt32(36 + pcm.count)); put("WAVEfmt ")
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(16000)); put(UInt32(32000)); put(UInt16(2)); put(UInt16(16))
        put("data"); put(UInt32(pcm.count))
        return out + pcm
    }
}
