import MeetCore
import SwiftUI

struct NotesView: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting
    @State private var people: Int?      // non-nil while the people count is being changed
    @State private var target: TranscriptLine.ID?

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 6)
            tabs.padding(.horizontal, 24).overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if model.notesAreOld, model.tab != .transcript, meeting.stage == .done { OldNotes() }
                        switch model.tab {
                        case .summary where meeting.stage != .done, .todos where meeting.stage != .done: NoNotes()
                        case .summary: SummaryTab(meeting: meeting)
                        case .todos: TodosTab(meeting: meeting)
                        case .timeline: TimelineTab(meeting: meeting)
                        case .transcript: TranscriptTab(meeting: meeting, playing: playingLine?.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 20)
                    .animation(.smooth(duration: 0.4), value: meeting.notes.map(\.text))   // titles get shorter after the notes are up
                }
                .id(model.tab)   // each tab opens at its top
                .onChange(of: playingLine?.id) { _, line in if model.player.isDragging, model.tab == .transcript { target = line } }
                .scrollDismissesKeyboard(.interactively)
                .task(id: target) {
                    guard let line = target else { return }
                    try? await Task.sleep(for: .milliseconds(50))   // the transcript has to be on screen first
                    withAnimation { scroll.scrollTo(line, anchor: .center) }
                    target = nil
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if let editing = model.editing {
                    EditBar(editing: editing)
                } else {
                    if let item = model.removed { UndoBar(item: item) }
                    if model.areNotesReady || (model.isWriting && model.tab != .summary && model.tab != .todos) { NotesBar().transition(.move(edge: .bottom).combined(with: .opacity)) }
                    if let time = model.player.time, let line = playingLine {
                        PlayerBar(meeting: meeting, line: line, time: time) { model.tab = .transcript; target = line.id }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
        .nameQuestions()
        .animation(.snappy, value: model.player.time == nil)
        .animation(.snappy, value: model.removed == nil)
        .animation(.snappy, value: model.areNotesReady)
        .animation(.snappy, value: people == nil)
    }

    private var playingLine: TranscriptLine? {
        guard let time = model.player.time else { return nil }
        return meeting.lines.last { $0.start <= time + 0.05 } ?? meeting.lines.first
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Editable(what: .title, text: meeting.heading) {
                Text(meeting.heading).tightLines().lineLimit(3).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            }
            .type(38, .semibold, tracking: -1.6).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                Text("\(meeting.startedAt.formatted(.dateTime.weekday().day().month())) · \(meeting.duration.clock)").foregroundStyle(.soft).frame(height: 44)
                if !meeting.speakers.isEmpty { Text(" · ").foregroundStyle(.soft) }
                if !meeting.speakers.isEmpty { Button { people = people == nil ? meeting.speakers.count : nil } label: {
                    Text(meeting.speakers.count == 1 ? "1 person" : "\(meeting.speakers.count) people").underline(pattern: .dot).frame(height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Change how many people spoke") }
            }
            .mono()
            if let count = people {
                VStack(alignment: .leading, spacing: 10) {
                    Text("How many people spoke?").type(16, .medium)
                    HStack(spacing: 8) {
                        stepper("minus", "One fewer", count > 2) { people = count - 1 }
                        Text("\(count)").type(24, .semibold).frame(width: 40)
                        stepper("plus", "One more", count < 6) { people = count + 1 }
                        Button {
                            people = nil
                            if count != meeting.speakers.count { model.relabel(people: count) }
                        } label: {
                            Text("Relabel voices").type(16, .semibold).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 48).background(.ink, in: .rect(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16).background(.surface, in: .rect(cornerRadius: 22)).padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stepper(_ icon: String, _ label: String, _ enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(enabled ? Color.ink : .faint)
                .frame(width: 48, height: 48).background(.white, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(label)
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(MeetingModel.Tab.allCases, id: \.self) { tab in
                let on = model.tab == tab
                if tab != .summary { Spacer(minLength: 6) }
                Button { model.tab = tab } label: {
                    HStack(spacing: 7) {
                        if on { Circle().fill(.dots).frame(width: 8, height: 8) }
                        Text(tab.rawValue).type(16, on ? .semibold : .regular).foregroundStyle(on ? Color.ink : .soft).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(height: 52).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Instead of "nothing was decided", which would be untrue when the notes never finished.
private struct NoNotes: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("The notes didn’t finish").sectionTitle()
                Text("The recording and transcript are safe. You can try the notes again any time.").type(18).lineSpacing(4).foregroundStyle(.soft)
            }
            Button("Try again") { model.player.close(); model.retry() }.buttonStyle(BigButton())
        }
        .padding(22).background(.surface, in: .rect(cornerRadius: 28))
    }
}

private struct OldNotes: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Text("Transcript changed.").type(15).foregroundStyle(.soft).frame(maxWidth: .infinity, alignment: .leading)
            Button { model.rewriteNotes() } label: {
                Text("Update the notes").type(15, .semibold).padding(.horizontal, 14).frame(minHeight: 40).background(.white, in: .rect(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8).background(.surface, in: .rect(cornerRadius: 20))
    }
}

private struct SummaryTab: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting

    var body: some View {
        let decisions = meeting.items(.decision), todos = meeting.items(.action)
        VStack(alignment: .leading, spacing: 22) {
            if let summary = meeting.summary {
                if summary.isEmpty {
                    Making()
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Editable(what: .summary, text: summary) { SummaryText(text: summary) }.type(20).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                        Text("Written by AI. Check names and dates.").type(14).foregroundStyle(.soft).arriving(1)
                    }
                }
            }
            if !model.doubts.isEmpty {
                Button { model.tab = .transcript } label: {
                    HStack {
                        Text(model.doubts.count == 1 ? "1 word may be misheard" : "\(model.doubts.count) words may be misheard").type(16, .medium)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.soft)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).arriving(1)
            }
            if !decisions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Decided").type(15).foregroundStyle(.soft)
                    ForEach(decisions) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top, spacing: 12) {
                                Editable(what: .note(item), text: item.title) { Text(item.title) }
                                    .type(24, .semibold, tracking: -0.8).frame(maxWidth: .infinity, alignment: .leading)
                                if item.needsCheck { CheckPill { model.play(from: item.time) } confirm: { model.confirm(item) } }
                            }
                            ChangedFrom(item: item)
                            QuoteButton(item: item, names: meeting.speakers.map(\.name)) { model.play(from: item.time) }
                        }
                        if item.id != decisions.last?.id { Color(hex: 0xDCE1E8).frame(height: 1).padding(.bottom, 6) }
                    }
                }
                .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 10)
                .background(.surface, in: .rect(cornerRadius: 28)).arriving(2)
            }
            if !todos.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("To-dos").sectionTitle().arriving(3)
                    ForEach(Array(todos.enumerated()), id: \.element.id) { i, item in
                        VStack(alignment: .leading, spacing: 0) {
                            Editable(what: .note(item), text: item.title) { Text(item.title).strikethrough(item.isDone) }.type(18).frame(maxWidth: .infinity, alignment: .leading)
                            Button { model.tab = .todos } label: {
                                HStack(spacing: 8) {
                                    Text(meeting.name(of: item.owner)).fontWeight(.medium).foregroundStyle(item.owner == .open ? Color.warn : .ink)
                                    Text(item.dueLabel)
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                                }
                                .type(15).foregroundStyle(.soft).frame(minHeight: 36).contentShape(.rect)
                            }
                            .buttonStyle(.plain).accessibilityHint("Opens the to-dos")
                        }
                        .arriving(4 + i)
                    }
                }
            }
            section("Main points", .point)
            section("Not decided", .question)
            section("Considered but dropped", .dropped)
            if meeting.notes.isEmpty {
                // The spoken lines only stand in for a summary. Beside one they would say everything twice.
                if meeting.summary == nil { WhatWasSaid(meeting: meeting) }
                else if meeting.summary != "" { Text("No decisions or to-dos were found. In the transcript you can make a to-do from any line.").type(15).lineSpacing(3).foregroundStyle(.soft) }
            } else { Text("Tap any text to change it.").type(14).foregroundStyle(.soft) }
        }
    }

    @ViewBuilder private func section(_ title: String, _ kind: NoteItem.Kind) -> some View {
        let items = meeting.items(kind)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).sectionTitle()
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .top, spacing: 12) {
                            Editable(what: .note(item), text: item.title) { Text(item.title) }.type(18).frame(maxWidth: .infinity, alignment: .leading)
                            if item.needsCheck { CheckPill { model.play(from: item.time) } confirm: { model.confirm(item) } }
                        }
                        ChangedFrom(item: item)
                        QuoteButton(item: item, names: meeting.speakers.map(\.name)) { model.play(from: item.time) }
                    }
                }
            }
        }
    }
}

// MARK: While the notes are being made

private extension MeetingModel {
    var doingNow: String { writing?.label ?? "Writing your notes" }
}

/// The dots stay until there is something to read.
private struct Making: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            DotField(mode: .making(model.writing), pulse: model.pulse, field: model.dots).frame(height: 270)
            HStack(spacing: 10) {
                Text(model.doingNow).type(18, .medium).contentTransition(.opacity)
                if let since = model.writingSince { Text(since, style: .timer).mono().foregroundStyle(.soft) }
            }
            .accessibilityElement(children: .combine)
            Text("Keep the app open. The transcript is ready to read.").type(15).foregroundStyle(.soft)
        }
        .frame(maxWidth: .infinity)
        .animation(.smooth, value: model.writing)
    }
}

/// For someone reading the transcript meanwhile.
private struct NotesBar: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Text(model.areNotesReady ? "Your notes are ready" : model.doingNow).type(16).contentTransition(.opacity)
            if let since = model.writingSince { Text(since, style: .timer).mono().opacity(0.7) }
            Spacer(minLength: 0)
            if model.areNotesReady { Button { model.tab = .summary } label: { Text("Open").type(16, .semibold).frame(minWidth: 56, minHeight: 44).contentShape(.rect) }.buttonStyle(.plain) }
        }
        .foregroundStyle(.white).padding(.leading, 18).padding(.trailing, 8).frame(height: 56)
        .background(.ink, in: .rect(cornerRadius: 20))
        .animation(.smooth, value: model.writing)
    }
}

/// Appears letter by letter out of the dots when it has just been written.
private struct SummaryText: View {
    @Environment(MeetingModel.self) private var model
    let text: String
    @State private var time = 0.0

    var body: some View {
        if #available(iOS 18, *), let start = model.landing {
            Text(text).textRenderer(Letters(time: time))
                .overlayPreferenceValue(Text.LayoutKey.self) { all in
                    GeometryReader { place in
                        Color.clear.onAppear {
                            guard let text = all.first else { return }
                            let corner = place.frame(in: .global).origin, at = place[text.origin]
                            model.dots.land(on: text.layout.map { $0.typographicBounds.rect.offsetBy(dx: corner.x + at.x, dy: corner.y + at.y) })
                        }
                    }
                    .allowsHitTesting(false)
                }
                .onAppear {
                    time = Date.now.timeIntervalSince(start)
                    withAnimation(.linear(duration: max(0, Writing.time - time))) { time = Writing.time }
                }
        } else { Text(text) }
    }
}

/// The rest of the notes follow the summary one by one, but only when they have just been written.
private struct Arriving: ViewModifier {
    @Environment(MeetingModel.self) private var model
    let place: Int
    @State private var isHere = false

    func body(content: Content) -> some View {
        let waits = model.landing != nil && !isHere
        content.opacity(waits ? 0 : 1).offset(y: waits ? 14 : 0)
            .onAppear { withAnimation(.smooth(duration: 0.5).delay(0.55 + 0.11 * Double(min(place, 9)))) { isHere = true } }
    }
}

private extension View {
    func arriving(_ place: Int) -> some View { modifier(Arriving(place: place)) }
}

/// A meeting without decisions or to-dos still happened: its own first lines say what it was about.
private struct WhatWasSaid: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting

    var body: some View {
        if meeting.lines.isEmpty {
            Text("No speech was heard in this recording.").type(18).foregroundStyle(.soft)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("What was said").sectionTitle()
                ForEach(meeting.lines.prefix(4)) { line in
                    VStack(alignment: .leading, spacing: 3) {
                        if let speaker = line.speaker { Text(meeting.name(of: .speaker(speaker))).type(15, .medium).foregroundStyle(.soft) }
                        Text(line.display).type(18).lineSpacing(4).lineLimit(5)
                    }
                }
                Button("Open the transcript") { model.tab = .transcript }.buttonStyle(BigButton(quiet: true))
                Text("No decisions or to-dos were found. In the transcript you can make a to-do from any line.").type(15).lineSpacing(3).foregroundStyle(.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ChangedFrom: View {
    let item: NoteItem
    var body: some View {
        if let old = item.changedFrom { Text("Changed from \(Text(old).strikethrough())").type(16).foregroundStyle(.soft) }
    }
}

private struct TodosTab: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting
    @State private var dating: NoteItem?     // the to-do whose date is being changed

    var body: some View {
        let todos = meeting.items(.action)
        VStack(spacing: 0) {
            if model.isWriting { Making().padding(.top, 10) }
            ForEach(todos) { item in
                HStack(alignment: .top, spacing: 8) {
                    Button { model.setDone(item, !item.isDone) } label: {
                        Circle().strokeBorder(item.isDone ? Color.dots : .ink, lineWidth: item.isDone ? 13 : 2).frame(width: 26, height: 26)
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).padding(.leading, -10).padding(.top, -9)
                    .accessibilityLabel(item.isDone ? "Mark not done: \(item.title)" : "Mark done: \(item.title)")
                    VStack(alignment: .leading, spacing: 4) {
                        Editable(what: .note(item), text: item.title) { Text(item.title).strikethrough(item.isDone) }.type(20, .semibold, tracking: -0.5)
                        Flow(spacing: 12) {
                            owner(item)
                            Button { dating = item } label: { Text(item.dueLabel).type(16).foregroundStyle(.soft).frame(minHeight: 36).contentShape(.rect) }
                                .buttonStyle(.plain).accessibilityLabel("Due: \(item.dueLabel). Change date")
                            if item.needsCheck { (CheckPill { model.play(from: item.time) } confirm: { model.confirm(item) }).frame(minHeight: 36) }
                        }
                        ChangedFrom(item: item)
                        QuoteButton(item: item, names: meeting.speakers.map(\.name)) { model.play(from: item.time) }
                    }
                }
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
            }
            if todos.isEmpty, !model.isWriting { Text("No to-dos came up.").type(18).foregroundStyle(.soft).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10) }
            if !model.isWriting {
                Button { model.tab = .transcript } label: {
                    Text("Missed one? \(Text("Pick its line").fontWeight(.semibold).foregroundStyle(.ink))").type(16).foregroundStyle(.soft)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Opens the transcript. Tap a line there, then Make a to-do.")
            }
        }
        .padding(.top, -10)
        .sheet(item: $dating) { open in DateSheet(item: todos.first { $0.id == open.id } ?? open) }   // the title can change meanwhile
        .onChange(of: todos.map(\.id)) { _, left in
            guard let open = dating, !left.contains(open.id) else { return }
            dating = nil
            model.problem = "“\(open.title)” turned out not to be a to-do, so it was removed."
        }
    }

    private func owner(_ item: NoteItem) -> some View {
        Menu {
            ForEach(meeting.speakers) { s in Button(s.name) { model.setOwner(item, .speaker(s.id)) } }
            Button("Someone else…") { model.ask = .init(title: "Who does this?") { name in
                model.setOwner(item, meeting.speaker(named: name).map { .speaker($0.id) } ?? .person(name))
            } }
            if item.owner != .open { Button("Nobody yet") { model.setOwner(item, .open) } }
        } label: {
            if item.owner == .open {
                Text("Open").type(15, .semibold).foregroundStyle(.warn)
                    .padding(.horizontal, 14).frame(minHeight: 36).background(.warnFill, in: .rect(cornerRadius: 13))
            } else {
                HStack(spacing: 7) {
                    if case .speaker(let id) = item.owner { Glyph(speaker: id) }
                    Text(meeting.name(of: item.owner)).type(16, .medium).foregroundStyle(.ink)
                }
                .frame(minHeight: 36)
            }
        }
        .accessibilityLabel(item.owner == .open ? "Open: choose an owner" : "Owner: \(meeting.name(of: item.owner))")
    }
}

private struct DateSheet: View {
    @Environment(MeetingModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: NoteItem
    @State private var date: Date

    init(item: NoteItem) {
        self.item = item
        _date = State(initialValue: item.due?.date ?? .now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).type(24, .semibold, tracking: -0.8).accessibilityAddTraits(.isHeader)
                if let spoken = item.due?.spoken, !spoken.isEmpty { Text("They said “\(spoken)”").type(16).foregroundStyle(.soft) }
            }
            DatePicker("Due date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(.ink)
            Button("Save date") { model.setDue(item, Calendar.current.startOfDay(for: date)); dismiss() }.buttonStyle(BigButton())
            if item.due != nil {
                Button { model.setDue(item, nil); dismiss() } label: { Text("Remove date").type(16, .medium).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                    .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.ink)
        .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .presentationDetents([.height(620)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.white)
    }
}

extension NoteItem {
    var dueLabel: String {
        guard let due else { return "No date given" }
        return due.date?.formatted(.dateTime.weekday().day().month()) ?? "“\(due.spoken)”"
    }
}

private struct TimelineTab: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 10) {
                ForEach(meeting.speakers) { s in
                    HStack(spacing: 8) {
                        Text(s.name).type(14, .medium).lineLimit(1).frame(width: 76, alignment: .leading)
                        Lane(count: 35) { bin in
                            // Lit by whoever is speaking mid-way, or by a remark too short to reach the middle.
                            let width = meeting.duration / 35, from = Double(bin) * width, mid = from + width / 2
                            return meeting.lines.contains {
                                $0.speaker == s.id && ($0.start...$0.end ~= mid || ($0.start >= from && $0.end <= from + width))
                            }
                        }
                    }
                }
                HStack { Text("00:00"); Spacer(); Text(meeting.duration.clock) }.mono().foregroundStyle(.soft).padding(.leading, 84)
            }
            .accessibilityElement().accessibilityLabel("Who spoke when, from the start to \(meeting.duration.clock)")
            VStack(spacing: 0) {
                ForEach(meeting.notes) { item in
                    Button { model.play(from: item.time) } label: { row(item) }
                        .buttonStyle(.plain).accessibilityLabel("Play from \(item.time.clock): \(item.title), \(note(item))")
                }
            }
        }
    }

    private func row(_ item: NoteItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(item.time.clock).mono().foregroundStyle(.soft).frame(minWidth: 40, alignment: .leading).padding(.top, 4)
            mark(item.kind).frame(width: 14, height: 14).padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).type(17, .semibold, tracking: -0.3)
                Text(note(item)).type(15).foregroundStyle(.soft)
            }
            .padding(.bottom, 16)
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        .background(alignment: .topLeading) {
            if item.id != meeting.notes.last?.id {
                GeometryReader { g in
                    Path { $0.move(to: CGPoint(x: 61, y: 25)); $0.addLine(to: CGPoint(x: 61, y: g.size.height)) }
                        .stroke(Color(hex: 0xBFC7D3), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 5]))
                }
            }
        }
        .contentShape(.rect)
    }

    @ViewBuilder private func mark(_ kind: NoteItem.Kind) -> some View {
        let grey = Color(hex: 0x8A93A1)
        switch kind {
        case .decision: Circle().fill(.dots)
        case .action: Circle().strokeBorder(.dots, lineWidth: 2.5)
        case .point: Circle().fill(grey)
        case .dropped, .question: Circle().strokeBorder(grey, lineWidth: 2)
        }
    }

    private func note(_ item: NoteItem) -> String {
        var parts: [String]
        switch item.kind {
        case .decision: parts = ["Decision"]
        case .action: parts = ["To-do", meeting.name(of: item.owner)] + (item.due == nil ? [] : [item.dueLabel])
        case .point: parts = ["Main point"]
        case .question: parts = ["Not decided"]
        case .dropped: parts = ["Dropped"]
        }
        if let old = item.changedFrom { parts.append("changed from \(old)") }
        if item.needsCheck { parts.append("Check") }
        return parts.joined(separator: " · ")
    }
}

/// A row of small dots where some are lit.
private struct Lane: View {
    let count: Int
    var on: Color = .dots, off: Color = .faint, big: CGFloat = 6.5, small: CGFloat = 3
    var finger: Double?          // which dot the finger is on; the dots around it swell
    let isOn: (Int) -> Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                if i > 0 { Spacer(minLength: 0) }
                let lit = isOn(i)
                Circle().fill(lit ? on : off).frame(width: lit ? big : small, height: lit ? big : small)
                    .scaleEffect(finger.map { 1 + (lit ? 1.5 : 2) * exp(-pow((Double(i) - $0) / 2.2, 2)) } ?? 1)
            }
        }
        .frame(height: 12)
    }
}

private struct TranscriptTab: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting
    let playing: TranscriptLine.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: meeting.speakers.count == 3 ? 3 : 2), spacing: 8) {
                ForEach(meeting.speakers) { NameField(speaker: $0) }
            }
            Text("Tap a name or any words to fix them.").type(14).foregroundStyle(.soft).padding(.vertical, 8)
            if let fix = model.doubts.first { WordCheck(meeting: meeting, fix: fix).padding(.horizontal, -4).padding(.bottom, 8) }
            ForEach(meeting.lines) { line in row(line).id(line.id) }
        }
    }

    private func row(_ line: TranscriptLine) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let speaker = line.speaker { Glyph(speaker: speaker).padding(.top, 3) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    SpeakerMenu(meeting: meeting, line: line)
                    Spacer()
                    if !line.doubtful.isEmpty { CheckPill { model.play(from: line.start) } confirm: { model.confirm(line) } }
                    Button { model.play(from: line.start) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill").font(.system(size: 10))
                            Text(line.start.clock).mono()
                        }
                        .frame(minHeight: 24).contentShape(.rect.inset(by: -12))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Play from \(line.start.clock)")
                }
                Editable(what: .line(line), text: line.display) { Text(marked(line)).frame(maxWidth: .infinity, alignment: .leading) }.type(18).lineSpacing(4)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(playing == line.id ? Color.highlight : .clear, in: .rect(cornerRadius: 18))
        .padding(.horizontal, -12)
    }

    private func marked(_ line: TranscriptLine) -> AttributedString {
        var text = AttributedString(line.display)
        for word in line.doubtful {
            if let range = text.range(of: word) { text[range].underlineStyle = Text.LineStyle(pattern: .dot, color: .warn) }
        }
        return text
    }
}

private struct NameField: View {
    @Environment(MeetingModel.self) private var model
    let speaker: Speaker
    @State private var name = ""
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 7) {
            Glyph(speaker: speaker.id)
            TextField(speaker.name, text: $name).type(16, .medium).focused($editing).submitLabel(.done).autocorrectionDisabled()
        }
        .padding(.horizontal, 10).frame(height: 44)
        .background(.surface, in: .rect(cornerRadius: 14))
        .accessibilityLabel("Rename \(speaker.name)")
        .onAppear { name = shown }
        .onChange(of: speaker.name) { name = shown }
        .onChange(of: editing) {
            if editing { return model.finishEditing() }
            if let new = name.trimmed { model.rename(speaker, to: new) }
            name = shown       // the new name comes back from the engine
        }
    }

    /// "Speaker 2" is only a hint, so there is nothing to delete before typing the name.
    private var shown: String { speaker.isUnnamed ? "" : speaker.name }
}

private struct PlayerBar: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting, line: TranscriptLine, time: TimeInterval
    let showLine: () -> Void
    @GestureState private var finger: CGFloat?
    @State private var width: CGFloat = 1

    var body: some View {
        let done = time / max(1, meeting.duration)
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Button { model.player.toggle() } label: {
                    Image(systemName: model.player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 20)).frame(width: 48, height: 48).contentShape(.rect)
                }
                .accessibilityLabel(model.player.isPlaying ? "Pause" : "Play")
                Button(action: showLine) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.display).type(16).lineLimit(1)
                        Text("\(line.speaker.map { meeting.name(of: .speaker($0)) } ?? "") \(time.clock)").mono().foregroundStyle(Color(hex: 0xB9C0CC))
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect)
                }
                .accessibilityHint("Shows this line in the transcript")
                Button { model.player.close() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: 0xB9C0CC)).frame(width: 48, height: 48).contentShape(.rect)
                }
                .accessibilityLabel("Close player")
            }
            .buttonStyle(.plain)
            Lane(count: 40, on: Color(hex: 0x8FA6FF), off: .soft, big: 5, finger: finger == nil ? nil : done * 39) { Double($0) / 39 <= done + 0.001 }
                .animation(.snappy(duration: 0.2), value: finger == nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .frame(height: 6)
                .contentShape(Rectangle().inset(by: -16))    // a finger needs more room than the dots take
                .gesture(DragGesture(minimumDistance: 0).updating($finger) { value, finger, _ in finger = value.location.x })
                .onChange(of: finger) { _, x in if let x { move(to: x / max(1, width) * meeting.duration) } else { model.dropDots() } }
                .sensoryFeedback(.selection, trigger: line.id) { _, _ in finger != nil }
                .padding(.horizontal, 14)
                .accessibilityElement().accessibilityLabel("Position in the recording").accessibilityValue(time.clock)
                .accessibilityAdjustableAction { way in
                    move(to: time + (way == .increment ? 15 : -15))
                    model.dropDots()
                }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 14)
        .background(.ink, in: .rect(cornerRadius: 26))
    }

    private func move(to position: TimeInterval) { model.player.drag(to: min(max(0, position), max(0, meeting.duration - 1))) }
}
