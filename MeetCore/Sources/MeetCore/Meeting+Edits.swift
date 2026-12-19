import Foundation

/// The user's corrections. Each one only says what changes; the engine saves and sends it, so every engine edits the same way.
extension Meeting {
    /// A task the speaker took on ("I'll do it") moves with the line, unless the user already chose who does it.
    public func changingSpeaker(of line: TranscriptLine.ID, to speaker: SpeakerID) -> [MeetingEvent] {
        guard var l = lines.first(where: { $0.id == line }), l.speaker != speaker else { return [] }
        let before = l.speaker.map(Owner.speaker)
        l.speaker = speaker
        l.speakerSetByUser = true
        return [.line(l)] + items.filter { $0.line == line && !$0.ownerSetByUser && $0.owner == before }.map { var i = $0; i.owner = .speaker(speaker); return .item(i) }
    }

    /// For someone the app did not hear as a separate voice.
    public func changingSpeaker(of line: TranscriptLine.ID, toPerson name: String) -> [MeetingEvent] {
        if let known = speaker(named: name) { return changingSpeaker(of: line, to: known.id) }
        let new = Speaker(id: nextSpeaker, name: name, isWearer: false)
        return [.speakers(speakers + [new])] + changingSpeaker(of: line, to: new.id)
    }

    /// One person was heard as two voices.
    public func joining(_ voice: SpeakerID, into other: SpeakerID) -> [MeetingEvent] {
        guard voice != other, let gone = speakers.first(where: { $0.id == voice }) else { return [] }
        let left = speakers.filter { $0.id != voice }.map { Speaker(id: $0.id, name: $0.name, isWearer: $0.isWearer || ($0.id == other && gone.isWearer)) }
        return lines.filter { $0.speaker == voice }.map { var l = $0; l.speaker = other; return .line(l) }
            + items.filter { $0.owner == .speaker(voice) }.map { var i = $0; i.owner = .speaker(other); return .item(i) }
            + [.speakers(left)]
    }

    /// The summary says "Speaker 1" until someone gives that voice a name. A real name is left alone: it may be in there for another reason.
    public func renamingInSummary(_ speaker: Speaker, to name: String) -> [MeetingEvent] {
        guard speaker.isUnnamed, let summary, summary.contains(speaker.name) else { return [] }
        return [.summary(summary.replacingOccurrences(of: speaker.name, with: name))]
    }

    public func changingTitle(of item: NoteItem.ID, to text: String) -> [MeetingEvent] { changing(item) { $0.text = text; $0.textSetByUser = true } }
    /// Only hidden, so it can be undone and a rewrite does not bring it back.
    public func removing(_ item: NoteItem.ID) -> [MeetingEvent] { changing(item) { $0.isRemoved = true } }
    public func restoring(_ item: NoteItem.ID) -> [MeetingEvent] { changing(item) { $0.isRemoved = false } }

    private func changing(_ item: NoteItem.ID, _ edit: (inout NoteItem) -> Void) -> [MeetingEvent] {
        guard var i = items.first(where: { $0.id == item }) else { return [] }
        edit(&i)
        return [.item(i)]
    }

    /// A to-do the app missed. It still comes from a line of the meeting, so it has a quote like every other note.
    public func addingTodo(_ id: NoteItem.ID, from line: TranscriptLine.ID) -> [MeetingEvent] {
        guard let l = lines.first(where: { $0.id == line }) else { return [] }
        return [.item(NoteItem(id: id, kind: .action, about: l.display, text: l.display, owner: l.speaker.map(Owner.speaker) ?? .open, due: nil,
                               quote: l.text, line: l.id, time: l.start, textSetByUser: true))]
    }

    /// For after voices are labelled again: a line whose speaker the user chose stays with that person,
    /// who is added back to the list if no voice was matched to them.
    public func keepingChosenSpeakers(in new: [TranscriptLine], _ voices: [Speaker]) -> (lines: [TranscriptLine], speakers: [Speaker]) {
        var after = self
        after.lines = new
        after.speakers = voices
        for old in lines where old.speakerSetByUser {
            guard let person = speakers.first(where: { $0.id == old.speaker })?.name,
                  let i = new.firstIndex(where: { $0.id == old.id || $0.start == old.start }) else { continue }
            if after.speaker(named: person) == nil { after.speakers.append(Speaker(id: after.nextSpeaker, name: person, isWearer: false)) }
            after.lines[i].speaker = after.speaker(named: person)!.id
            after.lines[i].speakerSetByUser = true
        }
        return (after.lines, after.speakers)
    }

    public func speaker(named name: String) -> Speaker? { speakers.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame } }
    private var nextSpeaker: SpeakerID { (speakers.map(\.id).max() ?? -1) + 1 }
}

extension Speaker {
    /// Still "Speaker 2", because nobody has said who it is.
    public var isUnnamed: Bool { name == "Speaker \(id + 1)" }
}

// MARK: Misheard words

extension WordFix {
    /// For a correction from Apple's spell checker or typed by the user. An empty `right` means nobody has said yet what it should be.
    public init(_ heard: String, to right: String, in lines: [TranscriptLine]) {
        let probe = WordFix(heard: heard, right: "\u{0}", isName: false, lines: [])
        self.init(heard: heard, right: right, isName: false, lines: lines.filter { probe.text(in: $0) != $0.text }.map(\.id))
    }

    func text(in text: String) -> String { self.text(in: TranscriptLine(id: UUID(), start: 0, end: 0, speaker: nil, text: text, isFinal: true)) }
}

extension Meeting {
    /// The notes and the summary repeat the misheard word, so they are corrected with the lines.
    public func correctingNotes(_ fix: WordFix) -> [MeetingEvent] {
        let changed = items.compactMap { item -> MeetingEvent? in
            var new = item
            new.text = fix.text(in: item.text)
            new.quote = fix.text(in: item.quote)
            if case .person(let name) = item.owner { new.owner = .person(fix.text(in: name)) }
            new.changedFrom = item.changedFrom.map { fix.text(in: $0) }
            return new == item ? nil : .item(new)
        }
        guard let summary, case let new = fix.text(in: summary), new != summary else { return changed }
        return changed + [.summary(new)]
    }
}
