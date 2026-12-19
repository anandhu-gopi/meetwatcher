import Foundation

/// The one place that says which models do the work. To try another one, write a type for its protocol (see `Models.swift`)
/// and put it here. Nothing else has to change.
public struct Parts: Sendable {
    public var listening: any AudioSource
    public var hindiAndEnglish: any SpeechModel
    public var english: (any SpeechModel)?          // nil: the one above does English too
    public var speakers: any SpeakerModel
    public var notes: (any NotesModel)?             // nil: phrase rules find the to-dos, and there is no summary

    public init(listening: any AudioSource, hindiAndEnglish: any SpeechModel, english: (any SpeechModel)? = nil, speakers: any SpeakerModel, notes: (any NotesModel)? = nil) {
        self.listening = listening; self.hindiAndEnglish = hindiAndEnglish; self.english = english; self.speakers = speakers; self.notes = notes
    }

    /// What the app uses. `folder` holds the model files: the app itself, or `models/` on the Mac. Nil when they are not there.
    public static func standard(from folder: URL, listening: any AudioSource = Microphone()) -> Parts? {
        let speech = folder.appending(path: "fluid/asr"), voices = folder.appending(path: "fluid/diar"), writer = folder.appending(path: "gemma/gemma-4-E2B-it-Q4_0.gguf")
        func isThere(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
        guard isThere(speech), isThere(voices) else { return nil }

        let nemotron = NemotronSpeech(folder: speech)                                       // NVIDIA
        var parts = Parts(listening: listening, hindiAndEnglish: nemotron, speakers: NemotronSpeakers(folder: voices))
        if #available(iOS 26, macOS 26, *) { parts.english = EnglishSpeech(ours: nemotron.english) }      // Apple, with NVIDIA for the live words
        if isThere(writer) { parts.notes = GemmaNotes(file: writer) }                       // Google
        return parts
    }
}
