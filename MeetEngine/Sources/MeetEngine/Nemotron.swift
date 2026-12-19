import Foundation
import NemotronKit

public actor NemotronSpeech: SpeechModel {
    // The model keeps writing in the script it is in, so English after Hindi comes out as "आई विल". One listener hears the whole
    // meeting; a second one, set to English, hears such phrases once more. Starting afresh instead made words disappear.
    private struct Ears { let all, english: StreamingNemotronMultilingualAsrManager }

    private let folder: URL
    private var loading: Task<Ears, Error>?
    private var settled: [Word] = [], upTo = 0.0        // finished phrases, and where the open one starts
    private var recent: [Float] = [], fed = 0
    private var onlyEnglish = false
    private var hello: [Word] = [], tried = 0.0         // see `greet`
    private static let chunk = 17920            // it works in steps of 1.12 s
    private static let lead = 0.6               // a word is written up to this long after it starts

    public init(folder: URL) { self.folder = folder }

    private func model() async throws -> Ears {
        if let loading { return try await loading.value }
        let task = Task { [folder] in
            let all = StreamingNemotronMultilingualAsrManager()
            try await all.loadModels(from: folder)
            await all.setLanguage("auto")
            let english = try await all.another()
            await english.setLanguage("en-US")
            return Ears(all: all, english: english)
        }
        loading = task
        do { return try await task.value } catch { loading = nil; throw error }
    }

    private func main(_ ears: Ears) -> StreamingNemotronMultilingualAsrManager { onlyEnglish ? ears.english : ears.all }

    public func load() async throws { _ = try await model() }
    public func begin() async throws { try await begin(onlyEnglish: false) }
    /// The same model, told that everything is English.
    public nonisolated var english: any SpeechModel { EnglishOnly(model: self) }

    func begin(onlyEnglish: Bool) async throws {
        self.onlyEnglish = onlyEnglish
        await main(try await model()).reset()
        settled = []; upTo = 0; recent = []; fed = 0; hello = []; tried = 0
    }

    public func hear(_ samples: [Float]) async throws -> [Word] {
        let ears = try await model()
        _ = try await main(ears).process(samples: samples)
        fed += samples.count
        recent = (recent + samples).suffix(30 * 16000)
        let open = try await settle(await main(ears).getTokenTimings(), ended: false, ears)
        try await greet(open, ended: false, ears)
        return Self.asSaid(hello + settled + open)
    }

    public func end() async throws -> [Word] {
        let ears = try await model()
        _ = try await settle(try await main(ears).finishWithTokenTimings().timings, ended: true, ears)
        try await greet([], ended: true, ears)
        return Self.asSaid(hello + settled)
    }

    /// It writes a word about 0.3 s after it is said.
    private static func asSaid(_ words: [Word]) -> [Word] { words.map { Word(text: $0.text, start: max(0, $0.start - 0.3), end: max(0, $0.end - 0.3)) } }

    /// "Hello, hello" is too short for it to tell the language, and then it writes nothing. So until the first word, English is tried too.
    private func greet(_ open: [Word], ended: Bool, _ ears: Ears) async throws {
        if onlyEnglish { return }
        if let first = settled.first ?? open.first {
            if let last = hello.last, first.start - last.end < 1.5 { hello = [] }       // it did hear it, only later
        } else if hello.isEmpty, ended || Double(fed) / 16000 - tried >= 3 {
            let now = Double(fed) / 16000
            hello = try await english(from: max(0, now - 5), to: now, ears)
            tried = now
        }
    }

    /// Finishes every phrase that is complete, and returns the words of the open one.
    private func settle(_ tokens: [TokenTiming], ended: Bool, _ ears: Ears) async throws -> [Word] {
        let from = (tokens.lastIndex { $0.startTime < upTo } ?? -1) + 1
        var open = Self.words(Array(tokens[from...]))
        let heard = ended ? .infinity : Double(fed / Self.chunk * Self.chunk) / 16000
        while let n = Lines.phrase(open, heard: heard) {
            let next = n < open.count ? open[n].start : open[n - 1].end
            settled += try await inEnglish(Array(open[..<n]), from: max(upTo, open[0].start - Self.lead), to: n < open.count ? next : next + Self.lead, ears)
            upTo = next
            open.removeFirst(n)
        }
        return open
    }

    /// "टू टू फाइव थर्टी" is heard again as English. What was written first stays when the second hearing finds clearly less.
    private func inEnglish(_ words: [Word], from: Double, to: Double, _ ears: Ears) async throws -> [Word] {
        guard Lines.isEnglishInHindiLetters(words.map(\.text)) else { return words }
        let again = try await english(from: from, to: to, ears)
        return Double(again.count) < 0.75 * Double(words.count) ? words : again
    }

    private func english(from: Double, to: Double, _ ears: Ears) async throws -> [Word] {
        let oldest = fed - recent.count, a = Int(from * 16000) - oldest, b = min(recent.count, Int(to * 16000) - oldest)
        guard a >= 0, a < b else { return [] }      // longer ago than the 30 s kept here
        await ears.english.reset()
        _ = try await ears.english.process(samples: Array(recent[a..<b]))
        return Self.words(try await ears.english.finishWithTokenTimings().timings).map { Word(text: $0.text, start: $0.start + from, end: $0.end + from) }
    }

    static func words(_ tokens: [TokenTiming]) -> [Word] {
        var out: [Word] = []
        for t in tokens {
            if t.token.hasPrefix("▁") || out.isEmpty {
                out.append(Word(text: String(t.token.drop { $0 == "▁" }), start: t.startTime, end: t.endTime))
            } else {
                if out[out.count - 1].text.isEmpty { out[out.count - 1].start = t.startTime }
                out[out.count - 1].text += t.token
                out[out.count - 1].end = t.endTime
            }
        }
        return out.reduce(into: []) { all, w in
            if !w.text.allSatisfy(\.isPunctuation) { all.append(w) } else if !all.isEmpty { all[all.count - 1].text += w.text }
        }
    }
}

public actor NemotronSpeakers: SpeakerModel {
    private struct Heard {
        var voices = Voices(likely: Data(), loud: Data()), waiting: [Float] = []

        mutating func add(_ results: [Nemotron3ChunkResult], last: Bool) {
            for r in results { waiting += r.probabilities.prefix(r.frameCount * Voices.count) }
            let size = 8 * Voices.count       // the model gives 10 ms frames
            let steps = last ? (waiting.count + size - 1) / size : waiting.count / size
            for s in 0..<steps {
                let part = waiting[(s * size)..<min(waiting.count, (s + 1) * size)], frames = Float(part.count / Voices.count)
                for p in 0..<Voices.count {
                    let sum = stride(from: part.startIndex + p, to: part.endIndex, by: Voices.count).reduce(Float(0)) { $0 + part[$1] }
                    voices.likely.append(UInt8(max(0, min(255, sum / frames * 255))))
                }
            }
            waiting.removeFirst(min(waiting.count, steps * size))
        }
    }

    private let folder: URL
    private var loading: Task<Void, Error>?, diarizer: Nemotron3Diarizer?, heard = Heard()
    private static let config = Nemotron3Config.preset(named: "fast")!

    public init(folder: URL) { self.folder = folder }

    public func load() async throws { _ = try await model() }

    private func model() async throws -> Nemotron3Diarizer {
        if let diarizer { return diarizer }
        let task = loading ?? Task {
            diarizer = Nemotron3Diarizer(config: Self.config, models: try await Nemotron3Models.load(config: Self.config, directory: folder, computeUnits: .cpuAndNeuralEngine))
        }
        loading = task
        do { try await task.value } catch { loading = nil; throw error }
        return diarizer!
    }

    public func begin() async throws {
        try await model().reset()
        heard = Heard()
    }

    public func hear(_ samples: [Float]) async throws -> Voices {
        let d = try await model(), step = Int(16000 * Voices.step)
        for i in stride(from: 0, to: samples.count, by: step) {
            heard.voices.loud.append(UInt8(max(0, min(100, decibels(samples[i..<min(samples.count, i + step)]) + 100))))
        }
        d.appendAudio(samples)
        heard.add(try d.processBufferedAudio(), last: false)
        return heard.voices
    }

    public func end() async throws -> Voices {
        heard.add(try await model().finishStream(), last: true)
        return heard.voices
    }
}

func decibels(_ samples: ArraySlice<Float>) -> Float {
    guard !samples.isEmpty else { return -100 }
    return 10 * log10(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count) + 1e-10)
}

private struct EnglishOnly: SpeechModel {
    let model: NemotronSpeech
    func load() async throws { try await model.load() }
    func begin() async throws { try await model.begin(onlyEnglish: true) }
    func hear(_ samples: [Float]) async throws -> [Word] { try await model.hear(samples) }
    func end() async throws -> [Word] { try await model.end() }
}
