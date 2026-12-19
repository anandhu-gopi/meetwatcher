import MeetCore
import SwiftUI

/// The text being changed. One at a time: starting on another one saves the first.
struct Editing: Equatable {
    enum What: Equatable { case title, summary, line(TranscriptLine), note(NoteItem) }
    let what: What
    let before: String
    var text: String

    var time: TimeInterval? {
        switch what {
        case .title, .summary: nil
        case .line(let line): line.start
        case .note(let item): item.time
        }
    }
}

/// Text that turns into a field when tapped, in the same place and size.
struct Editable<Label: View>: View {
    @Environment(MeetingModel.self) private var model
    let what: Editing.What
    let text: String
    @ViewBuilder let label: Label
    @FocusState private var focused: Bool

    private func isSame(_ other: Editing.What?) -> Bool {
        switch (what, other) {
        case (.title, .title), (.summary, .summary): true
        case (.line(let a), .line(let b)): a.id == b.id
        case (.note(let a), .note(let b)): a.id == b.id
        default: false
        }
    }

    var body: some View {
        if isSame(model.editing?.what) {
            TextField("", text: Binding { model.editing?.text ?? "" } set: { model.type($0) }, axis: .vertical)
                .focused($focused).submitLabel(.done).tint(.ink)
                .onAppear { focused = true }
                .onChange(of: focused) { _, on in if !on, isSame(model.editing?.what) { model.finishEditing() } }
        } else {
            label.multilineTextAlignment(.leading).contentShape(.rect)
                .onTapGesture { model.edit(what, text) }
                .accessibilityAddTraits(.isButton).accessibilityHint("Edits this text").accessibilityAction { model.edit(what, text) }
        }
    }
}

/// Sits on top of the keyboard, so the words can be heard while they are being fixed.
struct EditBar: View {
    @Environment(MeetingModel.self) private var model
    let editing: Editing

    var body: some View {
        HStack(spacing: 4) {
            if let time = editing.time {
                Button { if model.player.isPlaying { model.player.toggle() } else { model.play(from: time) } } label: {
                    item(model.player.isPlaying ? "Pause" : "Hear it", model.player.isPlaying ? "pause.fill" : "play.fill")
                }
            }
            switch editing.what {
            case .title, .summary: EmptyView()
            case .line(let line): Button { model.makeTodo(from: line) } label: { item("Make a to-do", "plus") }
            case .note(let note): Button { model.remove(note) } label: { item("Remove", "trash") }
            }
            Spacer(minLength: 0)
            Button { model.finishEditing() } label: {
                Text("Done").type(16, .semibold).foregroundStyle(.ink).padding(.horizontal, 18).frame(height: 40).background(.white, in: .rect(cornerRadius: 14))
            }
        }
        .buttonStyle(.plain).foregroundStyle(.white).lineLimit(1)
        .padding(.horizontal, 8).frame(height: 56)
        .background(.ink, in: .rect(cornerRadius: 20))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func item(_ name: String, _ icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
            Text(name).type(16, .medium)
        }
        .padding(.horizontal, 10).frame(height: 44).contentShape(.rect)
    }
}

struct UndoBar: View {
    @Environment(MeetingModel.self) private var model
    let item: NoteItem

    var body: some View {
        HStack(spacing: 12) {
            Text("Removed “\(item.title)”").type(16).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Button { model.undoRemove() } label: { Text("Undo").type(16, .semibold).frame(minWidth: 56, minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
        }
        .foregroundStyle(.white).padding(.leading, 18).padding(.trailing, 8).frame(height: 56)
        .background(.ink, in: .rect(cornerRadius: 20))
    }
}

/// Who said a line. One tap picks someone else; a voice nobody has named yet can be named right here.
struct SpeakerMenu: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting, line: TranscriptLine

    var body: some View {
        let current = meeting.speakers.first { $0.id == line.speaker }
        Menu {
            Section("Who said this?") {
                ForEach(meeting.speakers) { s in
                    Button { model.setSpeaker(of: line, to: s.id) } label: { if s.id == line.speaker { Label(s.name, systemImage: "checkmark") } else { Text(s.name) } }
                }
                Button("Someone else…") { model.ask = .init(title: "Who said this?") { model.setSpeaker(of: line, toPerson: $0) } }
            }
            if let current {
                let unused = current.isUnnamed ? model.names.filter { meeting.speaker(named: $0) == nil } : []
                Section("Every line by \(current.name)") {
                    ForEach(unused, id: \.self) { name in Button("This is \(name)") { model.rename(current, to: name) } }
                    Button(current.isUnnamed ? "Name this voice…" : "Change the name…") {
                        model.ask = .init(title: "Who is \(current.name)?", name: current.isUnnamed ? "" : current.name) { model.rename(current, to: $0) }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(current?.name ?? "Who said this?").type(15, .semibold).foregroundStyle(current == nil ? Color.soft : .ink)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.soft)
            }
            .lineLimit(1).frame(minHeight: 24).contentShape(.rect.inset(by: -10))
        }
        .accessibilityLabel("\(current?.name ?? "Nobody") said this. Change who")
    }
}

/// A name typed in a small dialog.
struct NameQuestion {
    let title: String
    var name = ""
    let answer: (String) -> Void
}

private struct Questions: ViewModifier {
    @Environment(MeetingModel.self) private var model
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(model.ask?.title ?? "", isPresented: Binding { model.ask != nil } set: { if !$0 { model.ask = nil } }) {
                let answer = model.ask?.answer
                TextField("Name", text: $name).autocorrectionDisabled()
                Button("Save") { if let clean = name.trimmed { answer?(clean) } }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: model.ask?.title) { name = model.ask?.name ?? "" }
            .alert("Is this the same \(model.twins?.known.name ?? "")?", isPresented: Binding { model.twins != nil } set: { if !$0 { model.twins = nil } }) {
                let twins = model.twins
                Button("Same person") { if let twins { model.join(twins) } }
                Button("Two people") { if let twins { model.rename(twins.voice, to: twins.known.name, force: true) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("If one person was heard as two voices, their lines are put together.") }
    }
}

extension View {
    func nameQuestions() -> some View { modifier(Questions()) }
}

extension String {
    /// Nil when nothing is left.
    var trimmed: String? {
        let clean = trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
}
