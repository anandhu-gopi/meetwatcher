import Foundation
import MeetCore

public struct Word: Codable, Sendable, Equatable {
    public var text: String
    public var start, end: TimeInterval
    public init(text: String, start: TimeInterval, end: TimeInterval) { self.text = text; self.start = start; self.end = end }
}

/// How likely each voice is at each moment, in steps of 80 ms. Kept on disk so changing the number of people is instant.
public struct Voices: Codable, Sendable {
    public static let step = 0.08, count = 8
    public var likely: Data     // steps × 8, 0...255
    public var loud: Data       // one per step, decibels + 100
    public init(likely: Data, loud: Data) { self.likely = likely; self.loud = loud }
}

/// Listening. For a new one: append the sound to the file as it comes in.
public protocol AudioSource: Sendable {
    /// Appends raw 16 kHz, 16-bit, mono samples to `file` until stopped. `level` is 0...1.
    func start(into file: URL, level: @escaping @Sendable (Float) -> Void) async throws
    func stop() async
}

/// What was said. For a new model: return every word so far with its times, and which of them are final.
public protocol SpeechModel: Sendable {
    func load() async throws
    /// False when this phone does not have it.
    func isHere() async -> Bool
    /// Forgets the previous meeting.
    func begin() async throws
    /// Returns every word so far. Words since the last pause can still change.
    /// The times are when a word was really said: they decide who said it.
    func hear(_ samples: [Float]) async throws -> [Word]
    /// Seconds up to which the words will not change any more.
    func sure() async -> Double
    func end() async throws -> [Word]
}

/// Who said it. For a new model: return how likely each of 8 voices is, every 80 ms.
public protocol SpeakerModel: Sendable {
    func load() async throws
    /// Forgets the previous meeting.
    func begin() async throws
    /// Whole steps of 80 ms, except for the last piece of a meeting.
    /// Returns everything so far; the labels run about a second behind the sound and never change later.
    func hear(_ samples: [Float]) async throws -> Voices
    func end() async throws -> Voices
}

/// To-dos, decisions and the summary. For a new model: answer with rows that each name the line they came from. The code checks them.
public protocol NotesModel: Sendable {
    /// `doing` is called when each step really begins, so the screen never guesses. A long meeting is read in parts, so the steps can come again.
    func notes(of meeting: Meeting, names: [String], doing: @escaping @Sendable (WritingStep) -> Void) async throws -> ModelNotes
}

/// What the English model throws when people speak Hindi: its text would be nonsense.
struct NotEnglish: Error {}

extension String { var isHindi: Bool { unicodeScalars.contains { (0x900..<0x980).contains($0.value) } } }

extension SpeechModel {
    public func isHere() async -> Bool { true }
    public func sure() async -> Double { .infinity }
}

/// Reads audio.pcm in order, also while it is still being written.
final class PCMReader {
    private let file: FileHandle
    init(_ url: URL) throws { file = try FileHandle(forReadingFrom: url) }
    deinit { try? file.close() }

    /// Samples read so far are never read again. With `whole`, gives nothing until that many are there.
    func next(_ count: Int, whole: Bool = false) throws -> [Float]? {
        let from = try file.offset()
        guard let data = try file.read(upToCount: count * 2), data.count >= 2, !whole || data.count == count * 2 else {
            try file.seek(toOffset: from)
            return nil
        }
        if data.count % 2 == 1 { try file.seek(toOffset: from + UInt64(data.count - 1)) }
        return data.prefix(data.count & ~1).withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
    }
}
