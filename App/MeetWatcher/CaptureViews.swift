import MeetCore
import SwiftUI

struct HomeView: View {
    @Environment(MeetingModel.self) private var model
    @State private var draft = ""
    @State private var isTyping = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 20) {
            Text("Phone down.\nJust talk.").headline()
            VStack(alignment: .leading, spacing: 10) {
                Text("Who’s in the room?").type(15).foregroundStyle(.soft)
                Flow {
                    ForEach(model.names, id: \.self) { name in
                        Button { model.names.removeAll { $0 == name } } label: {
                            HStack(spacing: 8) {
                                Text(name).type(16, .medium)
                                Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).foregroundStyle(.soft)
                            }
                            .padding(.leading, 16).padding(.trailing, 14).frame(height: 44)
                            .background(.surface, in: .rect(cornerRadius: 16))
                        }
                        .buttonStyle(.plain).accessibilityLabel("Remove \(name)")
                    }
                    NameInput(text: $draft, isTyping: $isTyping, font: AppFont.ui(16, .regular, at: type), onReturn: add)
                        .padding(.horizontal, 16).frame(width: 150, height: 44)
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color(hex: 0xCDD3DC), lineWidth: 1.5))
                }
            }
            if !isTyping, model.languages.count > 1 { LanguageChoice(choice: $model.language, all: model.languages) }
            Spacer(minLength: 0)
            if let last = model.last, !isTyping {
                Button { model.reopenLast() } label: {
                    HStack {
                        Text("Last: \(last.heading)").type(16, .medium).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.soft)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 10) {
                Button("Start listening") { add(); model.start() }.buttonStyle(BigButton())
                if !isTyping { ReadyNote(since: model.loadingSince, isSample: model.isSample) }
            }
        }
        .padding(.top, 12)
    }

    private func add() {
        let name = draft.trimmingCharacters(in: .whitespaces)
        draft = ""
        if !name.isEmpty, !model.names.contains(name) { model.names.append(name) }
    }
}

private struct LanguageChoice: View {
    @Binding var choice: SpokenLanguage
    let all: [SpokenLanguage]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What will you speak?").type(15).foregroundStyle(.soft)
            Flow {
                ForEach(all, id: \.self) { language in
                    let on = choice == language
                    Button { choice = language } label: {
                        HStack(spacing: 8) {
                            if on { Circle().fill(.dots).frame(width: 8, height: 8) }
                            Text(language == .english ? "English" : "Hindi + English").type(16, on ? .semibold : .regular).foregroundStyle(on ? Color.ink : .soft)
                        }
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(on ? Color.surface : .clear, in: .rect(cornerRadius: 16))
                        .overlay { if !on { RoundedRectangle(cornerRadius: 16).strokeBorder(Color(hex: 0xCDD3DC), lineWidth: 1.5) } }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .animation(.snappy, value: choice)
        }
    }
}

/// The first launch after installing is slow, so it says so instead of leaving people with a silent screen.
private struct ReadyNote: View {
    let since: Date?, isSample: Bool

    var body: some View {
        HStack(spacing: 8) {
            if let since {
                ProgressView().controlSize(.small)
                Text("Getting ready")
                Text(since, style: .timer)
            } else {
                Circle().fill(.dots).frame(width: 8, height: 8)
                Text(isSample ? "Sample meeting, mic is off" : "Ready")
            }
        }
        .mono().foregroundStyle(.soft).frame(minHeight: 20)
        .accessibilityElement(children: .combine)
        .sensoryFeedback(.success, trigger: since == nil)
    }
}

/// A SwiftUI field lets go of the keyboard on Return, so the start of the next name is lost. This one holds on to it.
private struct NameInput: UIViewRepresentable {
    @Binding var text: String
    @Binding var isTyping: Bool      // the keyboard is up, so there is less room
    let font: UIFont
    let onReturn: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = "Add a name"
        field.accessibilityLabel = "Add a name"
        field.autocapitalizationType = .words
        field.autocorrectionType = .no
        field.returnKeyType = .done
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.input = self
        field.font = font
        if field.text != text { field.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var input: NameInput
        init(_ input: NameInput) { self.input = input }

        @objc func changed(_ field: UITextField) { input.text = field.text ?? "" }

        func textFieldDidBeginEditing(_ field: UITextField) { input.isTyping = true }
        func textFieldDidEndEditing(_ field: UITextField) { input.isTyping = false }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            if field.text?.isEmpty ?? true { field.resignFirstResponder() } else { input.onReturn(); field.text = "" }
            return false
        }
    }
}

/// Shows that it is running even when nobody speaks, and that it hears you when you do.
private struct RecordingStatus: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let pulse: Pulse, since: Date

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 9) {
                Circle().fill(.dots).frame(width: 11, height: 11)
                    .phaseAnimator(still ? [1] : [1, 0.2]) { dot, opacity in dot.opacity(opacity) } animation: { _ in .easeInOut(duration: 0.7) }
                Text("Recording").type(20, .semibold, tracking: -0.5)
                TimelineView(.periodic(from: since, by: 1)) { Text($0.date.timeIntervalSince(since).clock).mono(18, .medium) }
            }
            .accessibilityElement(children: .combine)
            TimelineView(.periodic(from: since, by: 0.25)) { now in
                let hears = now.date.timeIntervalSince(pulse.heard) < 1.2
                let text = !hears ? "Listening" : pulse.near ? "Hearing you" : "Hearing the room"
                Text(pulse.voices > 1 ? "\(text) · \(pulse.voices) voices" : text).type(16, hears ? .medium : .regular).foregroundStyle(hears ? Color.ink : .soft)
                    .contentTransition(.opacity).animation(.easeOut(duration: 0.25), value: text)
            }
        }
    }
}

struct LiveView: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        let lines = model.meeting?.lines.suffix(30) ?? []
        VStack(spacing: 18) {
            RecordingStatus(pulse: model.pulse, since: model.meeting?.startedAt ?? .now)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if lines.isEmpty {
                        Group {
                            if let since = model.loadingSince {
                                Text("Getting the text ready, \(Text(since, style: .timer).monospacedDigit()). Keep talking: it’s all being recorded, and the text will catch up.")
                            } else {
                                Text("Ready. Your words appear here.")
                            }
                        }
                        .type(18).lineSpacing(4).foregroundStyle(.soft).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(lines) { line in
                        text(line, isOpen: line.id == lines.last?.id && !line.isFinal)
                            .type(23, .medium, tracking: -0.4).lineSpacing(3)
                            .foregroundStyle(line.isFinal ? Color.ink : .interim)
                            .animation(.easeOut(duration: 0.4), value: line.isFinal)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 56).padding(.bottom, 8)      // Hindi hangs below the line: हूं
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .frame(minHeight: 190)
            .mask(VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 56); Color.black })
            Button { model.stop() } label: {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 14, height: 14)
                    Text(model.isStopping ? "Stopping" : "Stop and write notes")
                }
            }
            .buttonStyle(BigButton()).disabled(model.isStopping)
        }
    }

    /// No-break spaces keep the three typing dots attached to the last word.
    private func text(_ line: TranscriptLine, isOpen: Bool) -> Text {
        guard isOpen else { return Text(line.display) }
        func dot(_ opacity: Double) -> Text {
            Text(Image(systemName: "circle.fill")).font(.system(size: 7)).baselineOffset(5).foregroundStyle(Color.dots.opacity(opacity))
        }
        return Text("\(line.display)\u{00A0}\(dot(1))\u{202F}\(dot(0.6))\u{202F}\(dot(0.3))")
    }
}

extension Stage {
    /// The steps shown after Stop, in order.
    static let steps: [Stage] = [.finishingText, .labellingSpeakers, .writingNotes]

    var label: String {
        switch self {
        case .recording: "Recording"
        case .finishingText: "Finishing the text"
        case .labellingSpeakers: "Labelling speakers"
        case .writingNotes: "Writing notes"
        case .checkingNotes: "Checking notes"
        case .done: "Done"
        }
    }

    var headline: String {
        switch self {
        case .labellingSpeakers: "Who said\nwhat?"
        case .writingNotes, .done: "Writing it\nall down."
        case .checkingNotes: "Checking\nevery word."
        default: "Last few\nwords."
        }
    }
}

/// In the order the notes model works. The words change only when it really moves on.
extension WritingStep {
    var label: String {
        switch self {
        case .reading: "Reading the conversation"
        case .todos: "Finding to-dos"
        case .decisions: "Finding decisions"
        case .summary: "Writing the summary"
        }
    }

    var headline: String {
        switch self {
        case .reading: "Reading it\nall back."
        case .todos: "Who does\nwhat?"
        case .decisions: "What was\ndecided?"
        case .summary: "Writing it\nall down."
        }
    }
}

/// The dots fill the screen. Below them, one line says what is happening.
struct WorkView: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        let stage = model.meeting?.stage ?? .finishingText
        let label = stage == .done ? (model.writing?.label ?? Stage.writingNotes.label) : stage.label
        VStack(spacing: 6) {
            Text(label).type(17, .medium).id(label).transition(.blurReplace)
            let isReadable = model.isWriting && stage == .done
            Button("Read the transcript") { model.readTranscript() }.buttonStyle(.plain).type(15).foregroundStyle(.soft).frame(minHeight: 44).contentShape(.rect)
                .opacity(isReadable ? 1 : 0).disabled(!isReadable).accessibilityHidden(!isReadable)      // always takes its place, so the dots don’t jump
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .animation(.smooth(duration: 0.45), value: label)
    }
}

struct FailedView: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Notes didn’t\nfinish.").headline()
            Text("Your recording and transcript are saved. Trying again picks up from \((model.failed ?? .writingNotes).label.lowercased()).")
                .type(18).lineSpacing(4).foregroundStyle(.soft).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                Button("Try again") { model.retry() }.buttonStyle(BigButton())
                if model.meeting?.lines.isEmpty == false { Button("Read the transcript") { model.readTranscript() }.buttonStyle(BigButton(quiet: true)) }
            }
        }
        .padding(.top, 18)
    }
}
