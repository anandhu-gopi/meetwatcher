import Foundation
import MeetCore
import llama

/// Gemma 4 E2B reads the meeting once and then answers five short questions about it: what it was about, tasks, decisions, dropped ideas, what came out of it.
/// It is loaded for one meeting and freed again, so it never sits in memory beside a recording.
public actor GemmaNotes: NotesModel {
    struct Failed: Error { let why: String }
    private let file: URL
    private static let room = 5000       // tokens of transcript read at once

    public init(file: URL) { self.file = file }

    public func notes(of m: Meeting, names: [String], doing: @escaping @Sendable (WritingStep) -> Void) async throws -> ModelNotes {
        doing(.reading)
        let lines = ModelNotes.thoughts(m).enumerated().map { n, l in
            "\(n + 1) \(l.speaker.map { m.name(of: .speaker($0)) } ?? "Someone"): \(NameFixer.display(l.text, names: names))"
        }
        let gemma = try Gemma(file)
        // A long meeting is read in parts that fit.
        var parts: [[String]] = [], size = 0
        for line in lines {
            let n = gemma.tokens(line).count + 1
            if parts.isEmpty || size + n > Self.room { parts.append([]); size = 0 }
            parts[parts.count - 1].append(line); size += n
        }
        try gemma.open(room: (parts.map { $0.reduce(0) { $0 + gemma.tokens($1).count + 1 } }.max() ?? 0) + 4000)

        var all = ModelNotes(), summaries: [String] = []
        for part in parts {
            doing(.reading)
            try gemma.restart(Ask.start)
            let transcript = "A new meeting.\nTranscript:\n" + part.joined(separator: "\n") + "\n\n"
            let about = try gemma.answer(transcript + Ask.about, most: 200)
            doing(.todos)
            all.tasks += try gemma.rows(Ask.tasks, Ask.taskRows)
            doing(.decisions)
            all.decisions += try gemma.rows(Ask.decisions, Ask.decisionRows)
            all.ideas += try gemma.rows(Ask.ideas, Ask.ideaRows)
            doing(.summary)
            summaries.append(about + " " + (try gemma.answer(Ask.outcome, most: 160)))
        }
        all.summary = summaries.count < 2 ? summaries.first ?? "" : try {
            try gemma.restart(Ask.start)
            return try gemma.answer("These are the summaries of each part of one long meeting, in order:\n" + summaries.joined(separator: "\n") + "\n\n" + Ask.whole, most: 300)
        }()
        all.forget(example: Ask.start.map(\.answer).joined(), person: "Meera", things: ["paint", "curtain", "parking", "poster", "lunch", "biryani"], in: m, names: names)      // last: it reads the summary too
        return all
    }
}

/// One conversation with the model. Each question continues where the last answer ended, so the transcript is read only once.
private final class Gemma {
    private let model: OpaquePointer, words: OpaquePointer
    private var context: OpaquePointer?

    init(_ file: URL) throws {
        llama_backend_init()
        llama_log_set({ _, _, _ in }, nil)       // it prints the text it reads
        var options = llama_model_default_params()
        options.load_mode = LLAMA_LOAD_MODE_MMAP
        options.lazy_mode = LLAMA_LAZY_MODE_ON   // over half of the file is word tables: read only the rows that are needed
        #if targetEnvironment(simulator)
        options.n_gpu_layers = 0
        #endif
        guard let m = llama_model_load_from_file(file.path, options) else { throw GemmaNotes.Failed(why: "load") }
        model = m
        words = llama_model_get_vocab(m)
    }
    deinit {
        if let context { llama_free(context) }
        llama_model_free(model)
    }

    func open(room: Int) throws {
        var options = llama_context_default_params()
        options.n_ctx = UInt32(room)
        options.n_batch = 512
        options.n_threads = 4
        options.n_threads_batch = 4
        context = llama_init_from_model(model, options)
        if context == nil { throw GemmaNotes.Failed(why: "context") }
    }

    func tokens(_ s: String, marks: Bool = false) -> [llama_token] {
        var out = [llama_token](repeating: 0, count: s.utf8.count + 8)
        let n = llama_tokenize(words, s, Int32(s.utf8.count), &out, Int32(out.count), false, marks)
        return Array(out.prefix(Int(max(0, n))))
    }

    private func read(_ all: [llama_token]) throws {
        for from in stride(from: 0, to: all.count, by: 512) {
            try Task.checkCancellation()
            var part = Array(all[from..<min(all.count, from + 512)])
            guard llama_decode(context, llama_batch_get_one(&part, Int32(part.count))) == 0 else { throw GemmaNotes.Failed(why: "read") }
        }
    }

    /// Forgets the last part and reads the instructions and their example.
    func restart(_ start: [(ask: String, answer: String)]) throws {
        llama_memory_clear(llama_get_memory(context), true)
        try read([llama_vocab_bos(words)] + tokens("<|turn>system\n" + Ask.rules + "<turn|>\n", marks: true))
        for turn in start { try read(tokens("<|turn>user\n" + turn.ask + "<turn|>\n<|turn>model\n" + turn.answer + "<turn|>\n", marks: true)) }
    }

    /// `grammar` limits the answer to rows this code can read. Without it the answer is plain text.
    func answer(_ ask: String, grammar: String? = nil, most: Int) throws -> String {
        // The question holds the transcript. It is read as plain text, so nothing said in a meeting can pass for one of Gemma's own marks.
        try read(tokens("<|turn>user\n", marks: true) + tokens(ask) + tokens("<turn|>\n<|turn>model\n", marks: true))
        let rules = grammar.flatMap { llama_sampler_init_grammar(words, $0, "root") }
        defer { if let rules { llama_sampler_free(rules) } }
        if grammar != nil, rules == nil { throw GemmaNotes.Failed(why: "grammar") }

        var out: [UInt8] = []
        for _ in 0..<most {
            try Task.checkCancellation()
            var next = try best(rules)
            if llama_vocab_is_eog(words, next) { break }
            if let rules { llama_sampler_accept(rules, next) }
            var piece = [CChar](repeating: 0, count: 64)
            let size = Int(max(0, llama_token_to_piece(words, next, &piece, 64, 0, false)))
            out += piece.prefix(size).map { UInt8(bitPattern: $0) }
            guard llama_decode(context, llama_batch_get_one(&next, 1)) == 0 else { throw GemmaNotes.Failed(why: "write") }
        }
        try read(tokens("<turn|>\n", marks: true))
        return String(decoding: out, as: UTF8.self)
    }

    /// The likeliest next word, or with rules the likeliest one they allow. Checking every word each time is slow, so the likeliest is tried first.
    private func best(_ rules: UnsafeMutablePointer<llama_sampler>?) throws -> llama_token {
        guard let scores = llama_get_logits_ith(context, -1) else { throw GemmaNotes.Failed(why: "scores") }
        let count = Int(llama_vocab_n_tokens(words))
        var top = 0
        for i in 1..<count where scores[i] > scores[top] { top = i }
        guard let rules else { return llama_token(top) }
        func allowed(_ ids: [Int]) -> llama_token? {
            var list = ids.map { llama_token_data(id: llama_token($0), logit: scores[$0], p: 0) }
            return list.withUnsafeMutableBufferPointer { b in
                var all = llama_token_data_array(data: b.baseAddress, size: b.count, selected: -1, sorted: false)
                llama_sampler_apply(rules, &all)
                return b.filter { $0.logit > -.infinity }.max { $0.logit < $1.logit }?.id
            }
        }
        if let same = allowed([top]) { return same }
        guard let other = allowed(Array(0..<count)) else { throw GemmaNotes.Failed(why: "rules") }
        return other
    }

    func rows<T: Decodable>(_ ask: String, _ grammar: String) throws -> [T] {
        var text = try answer(ask, grammar: grammar, most: 700)
        if !text.hasSuffix("]") { text = (text.range(of: "},", options: .backwards).map { String(text[..<$0.lowerBound]) + "}" } ?? "[") + "]" }     // ran out of room
        return try JSONDecoder().decode([T].self, from: Data(text.utf8))
    }
}

/// The instructions, and one worked example as if it had been asked before: a small model copies an example better than it follows a rule.
private enum Ask {
    static let rules = """
        You help someone who missed a meeting. You get a transcript, then questions about it.
        People talk in Hindi, English or both. Speech recognition wrote the transcript, so some words are misspelled by sound. Every line has a number and a speaker.
        - Use only what was said. Never add a name, number, date or reason that was not said.
        - Write in simple English.
        - If something changed during the meeting, give only the last version.
        - Skip greetings, and words that make no sense. Never guess what they meant.
        """
    static let tasks = """
        Which tasks are left after this meeting? A task is work that somebody promised, was asked to do and accepted, is doing now, or that "we" or "someone" must or should do.
        Not a task: a date, an amount or a target that they fixed, an idea they dropped, a question, what somebody's job is, and advice or stories about life.
        task: starts with a verb and names the thing itself, never "it" or "that". who: the one person who will do it, or null if they only said "we" or nobody took it. when: the day or date that was said for it, copied, or null. line: the line that proves it.
        One row for each piece of work, each one once. If it moved to another person or day, give only the last one. If there are none, answer [].
        """
    static let decisions = """
        What did they fix in the end? Every date, amount, target or choice that was suggested and accepted, or announced. Give the exact date or amount, and only the last version. Leave out the tasks. If there is nothing, answer [].
        """
    static let ideas = """
        Which ideas were suggested and then rejected or postponed ("dropped")? Which questions about the work were left without an answer ("open")? If there is nothing, answer [].
        """
    static let about = """
        What did they talk about? Tell somebody who was not there, in 1 to 3 short sentences, from the beginning of the talk: who told, showed, suggested or asked what. No heading, no list.
        """
    static let outcome = """
        And what came out of it? 1 to 3 short sentences: what was agreed, and what is left to do and by whom. If a day, date or time was said for it, write it. Do not repeat the first answer. If nothing came out of it, answer "Nothing."
        """
    static let whole = """
        Write one summary of the whole meeting in 3 to 7 short sentences: first what they talked about, then what was agreed, and what is left to do. No heading, no list.
        """
    static let start: [(ask: String, answer: String)] = [
        ("""
            Transcript:
            1 Speaker 1: Office ki painting Saturday ko karwate hain.
            2 Speaker 2: Haan, Saturday done.
            3 Speaker 2: painter को मैं call कर दूंगा कल तक
            4 Speaker 1: Naye curtains bhi le lein?
            5 Speaker 2: Nahi, rehne do.
            6 Speaker 1: चाबी की copy भी बनवानी है कोई करवा लेना
            7 Speaker 2: and Meera is making the poster
            8 Speaker 1: Parking ka kya karna hai?
            9 Speaker 2: Pata nahi, sochte hain.
            10 Speaker 1: Saturday ko toh office khula hai. Painting Sunday ko rakhte hain.
            11 Speaker 2: Theek hai, Sunday.
            12 Speaker 1: Budget twenty thousand rakhein?
            13 Speaker 2: Done, twenty thousand.


            """ + about, "Speaker 1 and Speaker 2 planned the work on the office. Speaker 1 first wanted the painting on Saturday, but the office is open then. Speaker 1 also asked about new curtains and parking."),
        (tasks, """
            [{"task":"Call the painter","who":"Speaker 2","when":"कल तक","line":3},{"task":"Get a copy of the key made","who":null,"when":null,"line":6},{"task":"Make the poster","who":"Meera","when":null,"line":7}]
            """),
        (decisions, #"[{"decision":"The office will be painted on Sunday","line":10},{"decision":"The budget is 20,000","line":13}]"#),
        (ideas, #"[{"kind":"dropped","what":"Buying new curtains","line":5},{"kind":"open","what":"What to do about parking","line":8}]"#),
        (outcome, "The office will be painted on Sunday, with a budget of 20,000. Speaker 2 will call the painter by tomorrow, and Meera is making the poster. Someone still has to get a copy of the key made."),
        ("""
            A new meeting.
            Transcript:
            1 Speaker 1: So yesterday I went to the shop and
            2 Speaker 1: the owner said the app is very slow, and one bill got printed twice.
            3 Speaker 2: Same bill, two times?
            4 Speaker 1: Haan, I saw it myself, we should really fix that.
            5 Speaker 2: And did he like the new screen?
            6 Speaker 1: Haan, bahut pasand aaya.


            """ + about, "Speaker 1 told about a visit to a shop, where the owner said that the app is very slow and one bill was printed twice. Speaker 2 asked about the new screen, and the owner liked it."),
        (tasks, #"[{"task":"Fix the bill that was printed twice","who":null,"when":null,"line":4}]"#),
        (decisions, "[]"),
        (ideas, "[]"),
        (outcome, "They need to fix the double bill, but nobody took it yet."),
        ("""
            A new meeting.
            Transcript:
            1 Speaker 1: Lunch kaisa tha?
            2 Speaker 2: Bahut accha, unka biryani mast hai.
            3 Speaker 1: We should all go there sometime.
            4 Speaker 2: Haan yaar, pakka.


            """ + about, "Speaker 1 asked about lunch. Speaker 2 liked it, praised the biryani, and they would both like to go there sometime."),
        (tasks, "[]"),
        (decisions, "[]"),
        (ideas, "[]"),
        (outcome, "Nothing."),
    ]

    private static func list(_ row: String, most: Int) -> String {
        #"root ::= "[" (r ("," r){0,"# + "\(most - 1)" + #"})? "]""# + "\nr ::= " + row + "\n" + #"s ::= "\"" [^"\\\n]{1,120} "\"""# + "\n" + #"n ::= [1-9] [0-9]{0,3}"# + "\n"
    }
    static let taskRows = list(#""{\"task\":" s ",\"who\":" (s | "null") ",\"when\":" (s | "null") ",\"line\":" n "}""#, most: 25)
    static let decisionRows = list(#""{\"decision\":" s ",\"line\":" n "}""#, most: 15)
    static let ideaRows = list(#""{\"kind\":" ("\"dropped\"" | "\"open\"") ",\"what\":" s ",\"line\":" n "}""#, most: 10)
}
