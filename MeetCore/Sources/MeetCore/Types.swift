// The contract between the screens and everything behind them. See docs/BACKEND.md, section 8.
import Foundation

public typealias MeetingID = UUID
public typealias SpeakerID = Int

public struct Speaker: Codable, Sendable, Identifiable, Equatable {
    public let id: SpeakerID
    public var name: String
    public var isWearer: Bool

    public init(id: SpeakerID, name: String, isWearer: Bool) {
        self.id = id; self.name = name; self.isWearer = isWearer
    }
}

public struct TranscriptLine: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public var start: TimeInterval
    public var end: TimeInterval
    public var speaker: SpeakerID?   // nil until speakers are labelled
    public var text: String          // as transcribed; the checks use this
    public var display: String       // digits where safe: "15 March"; the screens show this
    public var isFinal: Bool         // false = grey live text
    public var doubtful: [String]    // words to mark "Check"
    public var speakerSetByUser: Bool

    public init(id: UUID, start: TimeInterval, end: TimeInterval, speaker: SpeakerID?, text: String, display: String? = nil, isFinal: Bool, doubtful: [String] = [], speakerSetByUser: Bool = false) {
        self.id = id; self.start = start; self.end = end; self.speaker = speaker
        self.text = text; self.display = display ?? text; self.isFinal = isFinal; self.doubtful = doubtful; self.speakerSetByUser = speakerSetByUser
    }
}

public enum Owner: Codable, Sendable, Equatable {
    case speaker(SpeakerID)
    case person(String)              // named, but not in the meeting
    case open
}

public struct DueDate: Codable, Sendable, Equatable {
    public var spoken: String
    public var date: Date?           // nil = could not be worked out

    public init(spoken: String, date: Date?) { self.spoken = spoken; self.date = date }
}

public struct NoteItem: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable { case decision, action, dropped, question, point }
    public let id: UUID
    public var kind: Kind
    public var about: String         // "launch date"; same label when a detail changes
    public var text: String
    public var textSetByUser: Bool   // never replaced by a better title
    public var owner: Owner
    public var ownerSetByUser: Bool
    public var due: DueDate?
    public var quote: String
    public var line: TranscriptLine.ID
    public var time: TimeInterval
    public var changedFrom: String?
    public var needsCheck: Bool
    public var isDone: Bool
    public var isRemoved: Bool       // by the user; kept so that a rewrite does not bring it back

    public init(id: UUID, kind: Kind, about: String, text: String, owner: Owner, ownerSetByUser: Bool = false, due: DueDate?, quote: String, line: TranscriptLine.ID, time: TimeInterval, changedFrom: String? = nil, needsCheck: Bool = false, isDone: Bool = false, textSetByUser: Bool = false, isRemoved: Bool = false) {
        self.id = id; self.kind = kind; self.about = about; self.text = text; self.owner = owner; self.ownerSetByUser = ownerSetByUser
        self.due = due; self.quote = quote
        self.line = line; self.time = time; self.changedFrom = changedFrom; self.needsCheck = needsCheck; self.isDone = isDone
        self.textSetByUser = textSetByUser; self.isRemoved = isRemoved
    }
}

public struct Meeting: Codable, Sendable, Identifiable, Equatable {
    public let id: MeetingID
    public var title: String
    public var startedAt: Date
    public var speakers: [Speaker]
    public var lines: [TranscriptLine]
    public var items: [NoteItem]
    public var stage: Stage
    public var summary: String?      // nil = none, empty = being written

    public init(id: MeetingID, title: String, startedAt: Date, speakers: [Speaker] = [], lines: [TranscriptLine] = [], items: [NoteItem] = [], stage: Stage = .recording) {
        self.id = id; self.title = title; self.startedAt = startedAt; self.speakers = speakers
        self.lines = lines; self.items = items; self.stage = stage
    }
}

public enum Stage: String, Codable, Sendable, CaseIterable {
    case recording, finishingText, labellingSpeakers, writingNotes, checkingNotes, done
}

/// What the notes model is doing, in the order it does it. Only for the screen, never saved.
public enum WritingStep: Sendable, CaseIterable { case reading, todos, decisions, summary }

public enum MeetingEvent: Sendable {
    case level(Float)                        // 0...1, the raw loudness; VoiceMeter tells voices from the room
    /// While recording, when someone else starts to speak: voices are numbered from 0 in the order first heard.
    /// `late` is how many seconds ago they said it, so the screen never moves the wrong person's dots.
    case voice(SpeakerID, late: TimeInterval)
    case line(TranscriptLine)                // add, or replace the line with the same id
    case lineRemoved(TranscriptLine.ID)      // a mixed chunk was split
    case speakers([Speaker])
    case title(String)                       // the user named the meeting; empty = named after its main decision
    case stage(Stage)
    case summary(String?)                    // comes after the notes; empty while it is being written
    case writing(WritingStep)                // while the summary is empty: send it when the step really begins
    case item(NoteItem)                      // add, or replace the item with the same id
    case itemRemoved(NoteItem.ID)            // failed a check, or replaced by a later one
    case failed(Stage, message: String)      // saved work is kept; offer retry
}

/// Chosen before recording: the best English model cannot do Hindi or a mix of both.
public enum SpokenLanguage: String, Codable, Sendable, CaseIterable { case hindiAndEnglish, english }

public protocol MeetingEngine: Sendable {
    /// What this phone can really do. The screen asks only when there is more than one.
    func languages() async -> [SpokenLanguage]
    /// Called at launch and when the choice changes. Returns when live text can start in that language.
    func warmUp(for language: SpokenLanguage) async throws
    func start(title: String, names: [String], language: SpokenLanguage) async throws -> MeetingID
    /// Loads the models. Returns when live text can start, so a wait on the first launch is never silent.
    func warmUp() async throws
    func start(title: String, names: [String]) async throws -> MeetingID
    func stop() async
    /// First replays the meeting so far, then continues live. Reopening an old meeting uses the same call.
    func events(_ id: MeetingID) async -> AsyncStream<MeetingEvent>
    func retry(_ id: MeetingID) async        // continues from the last finished stage

    func list() async throws -> [Meeting]
    func delete(_ id: MeetingID) async throws
    /// Raw 16 kHz, 16-bit, mono PCM with no header, the same bytes as audio.pcm.
    func audio(_ id: MeetingID, from: TimeInterval, to: TimeInterval) async throws -> Data
    func markdown(_ id: MeetingID) async throws -> String

    func rename(_ speaker: SpeakerID, to name: String, in id: MeetingID) async throws
    func relabel(people: Int, in id: MeetingID) async throws
    func edit(_ line: TranscriptLine.ID, text: String, in id: MeetingID) async throws
    func setDone(_ item: NoteItem.ID, _ done: Bool, in id: MeetingID) async throws
    func setOwner(_ item: NoteItem.ID, _ owner: Owner, in id: MeetingID) async throws
    func setDue(_ item: NoteItem.ID, _ date: Date?, in id: MeetingID) async throws
    func confirm(item: NoteItem.ID, in id: MeetingID) async throws          // "this is right": clears Check
    func confirm(line: TranscriptLine.ID, in id: MeetingID) async throws    // clears its doubtful words
    func rewriteNotes(_ id: MeetingID) async // after the user edits the transcript
    /// Applies, saves and sends the events `change` returns. Every edit in Meeting+Edits.swift goes through this.
    func update(_ id: MeetingID, _ change: @Sendable (Meeting) -> [MeetingEvent]) async throws
}

/// For an engine with one model for everything.
extension MeetingEngine {
    public func languages() async -> [SpokenLanguage] { [.hindiAndEnglish] }
    public func warmUp(for language: SpokenLanguage) async throws { try await warmUp() }
    public func start(title: String, names: [String], language: SpokenLanguage) async throws -> MeetingID { try await start(title: title, names: names) }
}
