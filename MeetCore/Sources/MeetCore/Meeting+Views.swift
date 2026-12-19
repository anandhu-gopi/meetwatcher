import Foundation

extension Meeting {
    /// The one place an event changes a meeting. Screens and engines both use it, so they cannot disagree.
    public mutating func apply(_ event: MeetingEvent) {
        switch event {
        case .line(let line):
            Self.upsert(line, into: &lines)
            lines.sort { $0.start < $1.start }
        case .lineRemoved(let id): lines.removeAll { $0.id == id }
        case .speakers(let all): speakers = all
        case .title(let name): title = name
        case .stage(let next): stage = next
        case .summary(let text): summary = text
        case .item(let item):
            Self.upsert(item, into: &items)
            items.sort { $0.time < $1.time }
        case .itemRemoved(let id): items.removeAll { $0.id == id }
        case .level, .voice, .writing, .failed: break
        }
    }

    private static func upsert<T: Identifiable>(_ new: T, into all: inout [T]) {
        if let i = all.firstIndex(where: { $0.id == new.id }) { all[i] = new } else { all.append(new) }
    }

    public var duration: TimeInterval { lines.last?.end ?? 0 }

    /// Nothing is shown before it has passed the checks, so notes that stopped half-way count as no notes.
    public var notes: [NoteItem] { stage == .done ? items.filter { !$0.isRemoved } : [] }
    public func items(_ kind: NoteItem.Kind) -> [NoteItem] { notes.filter { $0.kind == kind } }

    public func name(of owner: Owner) -> String {
        switch owner {
        case .speaker(let id): speakers.first { $0.id == id }?.name ?? "Speaker \(id + 1)"
        case .person(let name): name
        case .open: "Open"
        }
    }

    /// Built only from checked items, so it never says anything the meeting did not.
    public var heading: String {
        if !title.isEmpty { return title }
        let sure = items(.decision).filter { !$0.needsCheck }
        let best = (sure.last { $0.changedFrom != nil } ?? sure.first)?.title
        // A whole spoken sentence is no title, and can even open with the old date.
        return best.flatMap { $0.split(separator: " ").count <= 6 ? $0 : nil }
            ?? "Meeting on " + startedAt.formatted(.dateTime.day().month(.wide))
    }

    public func markdown() -> String {
        func at(_ t: TimeInterval) -> String { "[\(t.clock)]" }
        func changed(_ i: NoteItem) -> String { i.changedFrom.map { " (changed from \($0))" } ?? "" }
        func check(_ i: NoteItem) -> String { i.needsCheck ? " **Check**" : "" }
        var out = ["# \(heading)", "", startedAt.formatted(date: .long, time: .shortened) + " · " + speakers.map(\.name).joined(separator: ", ")]
        if stage != .done { out += ["", "The notes were not finished. This is the transcript only."] }
        func section(_ title: String, _ rows: [String]) {
            if !rows.isEmpty { out += ["", "## \(title)", ""] + rows }
        }
        if let summary, !summary.isEmpty { section("Summary", [summary]) }
        section("To-dos", items(.action).map { i in
            let due = i.due.map { d in d.date.map { $0.formatted(.dateTime.weekday().day().month()) } ?? "“\(d.spoken)”" } ?? "no date"
            return "- [\(i.isDone ? "x" : " ")] \(i.title) · \(name(of: i.owner)) · \(due)\(changed(i))\(check(i)) \(at(i.time))"
        })
        section("Decisions", items(.decision).map { "- \($0.title)\(changed($0))\(check($0)) \(at($0.time))" })
        section("Main points", items(.point).map { "- \($0.title)\(check($0)) \(at($0.time))" })
        section("Not decided", items(.question).map { "- \($0.title)\(changed($0))\(check($0)) \(at($0.time))" })
        section("Considered but dropped", items(.dropped).map { "- \($0.title)\(changed($0))\(check($0)) \(at($0.time))" })
        section("Transcript", lines.map { l in "\(at(l.start)) **\(l.speaker.map { name(of: .speaker($0)) } ?? "?")**: \(l.display)  " })
        return out.joined(separator: "\n") + "\n"
    }
}

extension NoteItem {
    /// `text` can be just the short label ("feedback deck"), so it gets a capital. "iPhone demo" stays as it is.
    public var title: String {
        let first = text.prefix { $0 != " " }
        return first == first.lowercased() ? text.prefix(1).uppercased() + text.dropFirst() : text
    }

    /// The title is still the speaker's own sentence, so showing the quote under it would say everything twice.
    public func isOwnWords(names: [String]) -> Bool {
        let said = NameFixer.display(quote, names: names).lowercased(), title = text.lowercased()
        func words(_ s: String) -> Int { s.split(separator: " ").count }
        return title.contains(said) || (said.contains(title) && words(title) * 10 >= words(said) * 6)
    }
}

extension TimeInterval {
    /// mm:ss
    public var clock: String {
        let s = Int(Swift.max(0, self))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
