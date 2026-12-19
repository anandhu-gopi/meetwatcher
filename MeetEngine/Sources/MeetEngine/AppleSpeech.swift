import AVFoundation
import MeetCore
import os
import Speech

/// For meetings in English. Our model writes each word within a second. Apple's comes at the end of a sentence, but is better
/// at dates, times and sentences, so its text replaces ours as soon as it is sure.
/// On a busy device Apple's sometimes never answers. So ours always hears everything too, and nothing here waits long for Apple's.
private let log = Logger(subsystem: "app.meetwatcher", category: "engine")

@available(iOS 26, macOS 26, *)
public actor EnglishSpeech: SpeechModel {
    private struct Failed: Error {}
    private let ours: any SpeechModel, apple: @Sendable (_ guessing: Bool) -> any AppleListener, patience: Double
    private var exact: (any AppleListener)?, standIn: (any AppleListener)?
    private var loading: Task<Void, Error>?, loaded = false, broken = false
    private var missed: [Float]? = []       // the sound so far, while the stand-in is listening; nil once the others have it
    private var isOursListening = false
    private var count = 0                   // samples heard
    private var heard: Double { Double(count) / 16000 }

    /// `ours` writes each word at once and is told that everything is English.
    public init(ours: any SpeechModel) { self.init(ours: ours, apple: { AppleSpeech(guessing: $0) }) }
    init(ours: any SpeechModel, apple: @escaping @Sendable (Bool) -> any AppleListener, patience: Double = 5) {
        self.ours = ours; self.apple = apple; self.patience = patience
    }

    public func isHere() async -> Bool { await within(3) { await AppleSpeech.locale() != nil } ?? false }

    /// Ours takes half a minute the first time on a phone. Nobody waits for that: until then Apple's quick guesses stand in.
    public func load() async throws {
        let ours = Task { try await self.loadOurs() }
        if await within(3, { [apple] in try await apple(false).load() }) == nil { try await ours.value }
    }

    private func loadOurs() async throws {
        let task = loading ?? Task { try await ours.load() }
        loading = task
        do { try await task.value; loaded = true; broken = false } catch { loading = nil; broken = true; throw error }
    }

    public func begin() async throws {
        for old in [exact, standIn].compactMap({ $0 }) { await within(3) { await old.stop() } }
        (exact, standIn, missed, isOursListening, count) = (nil, nil, [], false, 0)
        if !loaded {
            broken = false
            standIn = apple(true)
            await standIn?.begin()
            Task { try await self.loadOurs() }
        }
    }

    /// Ends the stand-in and starts the other two. They still have to hear the sound it gives back.
    /// Two of Apple's listeners at the same time disturb each other: in one of three tries the main one lost what was said while both ran.
    private func takeOver() async throws -> [Float] {
        guard let before = missed else { return [] }
        missed = nil
        if let old = standIn { standIn = nil; await within(3) { await old.stop() } }
        exact = apple(false)
        await exact?.begin()
        if loaded { try await ours.begin(); isOursListening = true }
        return before
    }

    public func hear(_ samples: [Float]) async throws -> [Word] {
        count += samples.count
        if missed != nil, !loaded, !broken {
            missed? += samples
            return await standIn?.hear(samples).words ?? []
        }
        let sound = try await takeOver() + samples
        let (sure, upTo) = await exact?.hear(sound) ?? ([], 0)
        let quick = isOursListening ? try await ours.hear(sound) : []
        try await check(quick)
        var rest = quick.filter { $0.start >= upTo }
        // Ours writes a word slightly after it is said, so the last one can come twice.
        if let last = sure.last, let first = rest.first, first.start < upTo + 1, Normalizer.tokens(last.text) == Normalizer.tokens(first.text) { rest.removeFirst() }
        return sure + rest
    }

    /// Ours was told that everything is English, and still hears Hindi. One Hindi sentence in an English meeting is not enough.
    private func check(_ words: [Word]) async throws {
        let hindi = words.count { $0.text.isHindi }
        guard hindi >= 12, hindi * 10 >= words.count * 3 else { return }
        if let exact { await within(3) { await exact.stop() } }
        throw NotEnglish()
    }

    /// Apple's text comes at the end of a sentence. After half a minute it is not coming.
    public func sure() async -> Double { max(await exact?.upTo ?? 0, heard - 30) }

    public func end() async throws -> [Word] {
        let sound = try await takeOver()        // not empty when the meeting was over before ours was ready
        if !sound.isEmpty {
            _ = await exact?.hear(sound)
            if isOursListening { _ = try await ours.hear(sound) }
        }
        let better = await finish(exact)
        // One "Yeah." from a whole meeting means that Apple's lost it. People say two to three words a second, so with less than one
        // every two seconds ours is worth the wait.
        if !isOursListening, !better.isEmpty, Double(better.count) >= heard / 2 { return better }
        do {
            if !isOursListening {
                try await loadOurs()
                guard sound.count == count else { throw Failed() }      // ours missed some: the engine reads the recording again
                try await ours.begin()
                _ = try await ours.hear(sound)
            }
            let words = try await ours.end()
            try await check(words)
            log.notice("MEASURE \(Int(self.heard)) s of sound: Apple \(better.count) words, ours \(words.count)")
            return better.count * 10 >= words.count * 7 ? better : words
        } catch where !better.isEmpty && !(error is NotEnglish) { return better }
    }

    /// Waits for as long as Apple's text keeps coming.
    private func finish(_ apple: (any AppleListener)?) async -> [Word] {
        guard let apple else { return [] }
        let ending = Task { try await apple.end() }
        var before = await apple.upTo
        while true {
            if let words = await within(patience, { try await ending.value }) { return words }
            let now = await apple.upTo
            guard now > before else { break }
            before = now
        }
        Task { await apple.stop() }
        return []
    }
}

protocol AppleListener: Sendable {
    func load() async throws
    func begin() async
    /// The words so far, and the moment up to which they are finished.
    func hear(_ samples: [Float]) async -> (words: [Word], upTo: Double)
    var upTo: Double { get async }
    func end() async throws -> [Word]
    func stop() async
}

/// Nil when it fails or takes longer. It is left running then, because what hangs cannot be cancelled either.
@discardableResult
private func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async -> T? {
    let (first, done) = AsyncStream.makeStream(of: T?.self)
    Task { done.yield(try? await work()) }
    Task { try? await Task.sleep(for: .seconds(seconds)); done.yield(nil) }
    for await x in first { return x }
    return nil
}

/// The English that comes with the phone. It knows no Hindi.
@available(iOS 26, macOS 26, *)
actor AppleSpeech: AppleListener {
    private struct Missing: Error {}
    private let guessing: Bool
    private var analyzer: SpeechAnalyzer?, input: AsyncStream<AnalyzerInput>.Continuation?, results: Task<Void, Error>?
    private var sure: [Word] = [], guess: [Word] = [], silent = true
    private(set) var upTo = 0.0
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

    /// `guessing` shows words while they are being said, but the finished text gets worse from it.
    init(guessing: Bool = false) { self.guessing = guessing }

    /// Only what is on the phone already counts: the app never downloads anything.
    static func locale() async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        let here = await SpeechTranscriber.installedLocales
        return ["en-IN", "en-GB", "en-US"].lazy.compactMap { id in here.first { $0.identifier(.bcp47) == id } }.first
    }

    private func make() async throws -> (SpeechAnalyzer, SpeechTranscriber) {
        guard let locale = await Self.locale() else { throw Missing() }
        _ = try? await AssetInventory.reserve(locale: locale)       // it is already here; iOS wants to know who uses it
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: guessing ? [.volatileResults, .fastResults] : [], attributeOptions: [.audioTimeRange])
        return (SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .processLifetime)), t)
    }

    func load() async throws { try await make().0.prepareToAnalyze(in: format) }

    /// Returns at once: what is said before Apple's is ready waits in the stream.
    func begin() {
        let (sound, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        results = Task {
            do {
                let (analyzer, transcriber) = try await make()
                self.analyzer = analyzer
                async let fed: Void = Self.feed(sound, to: analyzer)
                for try await r in transcriber.results { add(r) }
                try await fed
            } catch is CancellationError {} catch {
                log.error("apple speech: \(error)")
                throw error
            }
        }
    }

    /// Stop can come before the analyzer is ready. So what feeds it also tells it that the sound is over, and nothing gets lost.
    private static func feed(_ sound: AsyncStream<AnalyzerInput>, to analyzer: SpeechAnalyzer) async throws {
        do {
            if let last = try await analyzer.analyzeSequence(sound) { return try await analyzer.finalizeAndFinish(through: last) }
        } catch { await analyzer.cancelAndFinishNow(); throw error }
        await analyzer.cancelAndFinishNow()
    }

    func stop() async {
        input?.finish()
        results?.cancel()
        await analyzer?.cancelAndFinishNow()
    }

    private func add(_ r: SpeechTranscriber.Result) {
        let words = Self.words(r.text, from: r.range.start.seconds, to: r.range.end.seconds)
        guess = r.isFinal ? [] : words
        if r.isFinal {
            sure += words
            upTo = r.range.end.seconds
        }
    }

    func hear(_ samples: [Float]) -> (words: [Word], upTo: Double) {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        for (i, x) in samples.enumerated() { buffer.int16ChannelData![0][i] = Int16(max(-32768, min(32767, x * 32768))) }
        input?.yield(AnalyzerInput(buffer: buffer))
        silent = false
        return (sure + guess, upTo)
    }

    func end() async throws -> [Word] {
        guard !silent else { await stop(); return [] }       // without any sound Apple's never ends
        input?.finish()
        try await results?.value
        return sure
    }

    static func words(_ text: AttributedString, from: Double, to: Double) -> [Word] {
        var out: [Word] = [], open = false
        for run in text.runs {
            let time = run.audioTimeRange, start = time?.start.seconds ?? out.last?.end ?? from, end = time?.end.seconds ?? start
            for c in text[run.range].characters {
                if c.isWhitespace { open = false; continue }
                if !open { out.append(Word(text: "", start: start, end: end)); open = true }
                out[out.count - 1].text.append(c)
                out[out.count - 1].end = max(out[out.count - 1].end, end)
            }
        }
        // Apple counts the pause before a word as part of it, and then the first word of a turn goes to whoever spoke before.
        return out.map { Word(text: $0.text, start: max($0.start, $0.end - 0.2 - 0.07 * Double($0.text.count)), end: $0.end) }
    }
}
