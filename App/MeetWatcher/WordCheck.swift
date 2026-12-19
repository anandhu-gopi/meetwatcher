import MeetCore
import SwiftUI

/// What the user decided about words before, for all meetings. It stays on the phone.
enum WordMemory {
    private static func saved(_ key: String) -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    private static func add(_ value: String, to key: String) { UserDefaults.standard.set(saved(key).union([value]).sorted(), forKey: key) }

    static var accepted: Set<String> { saved("acceptedWords") }
    static var rejected: Set<String> { saved("rejectedWords") }
    /// Typed at a start or while fixing a word, so a name is known the next time it is misheard.
    static var names: Set<String> { saved("knownNames") }
    static func accept(_ fix: WordFix) { add(fix.id, to: "acceptedWords") }
    static func reject(_ fix: WordFix) { add(fix.id, to: "rejectedWords") }
    static func learn(_ name: String) { add(name, to: "knownNames") }
}

extension WordFix {
    /// Only the user can say what it should be.
    var isAsked: Bool { right.isEmpty }
}

/// One word at a time, always in the same place, so ten of them are ten quick taps. Nothing changes before Accept.
struct WordCheck: View {
    @Environment(MeetingModel.self) private var model
    let meeting: Meeting
    let fix: WordFix

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(fix.isAsked ? "Is this name right?" : "Heard right?").type(15).foregroundStyle(.soft)
                Spacer()
                if model.doubts.count > 1 { Text("\(model.doubts.count) left").mono().foregroundStyle(.soft).contentTransition(.numericText()) }
            }
            Group {
                if fix.isAsked { Text(fix.heard) } else { Text("\(Text(fix.heard).foregroundStyle(.soft)) → \(fix.right)") }
            }
            .type(24, .semibold, tracking: -0.8).fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(fix.isAsked ? fix.heard : "Change \(fix.heard) to \(fix.right)")
            if let line = meeting.lines.first(where: { $0.id == fix.lines.first }) {
                Button { model.play(from: line.start) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("“\(line.display)”").type(16).foregroundStyle(.soft).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill").font(.system(size: 10))
                            Text(line.start.clock).mono()
                        }.fixedSize()
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Play from \(line.start.clock): \(line.display)")
            }
            HStack(spacing: 8) {
                Button { model.reject(fix) } label: { label(fix.isAsked ? "It’s right" : "Reject", dark: false) }
                Button {
                    if fix.isAsked { model.ask = .init(title: "What should “\(fix.heard)” be?") { model.correct(fix.heard, to: $0) } } else { model.accept(fix) }
                } label: { label(fix.isAsked ? "Fix it" : fix.lines.count > 1 ? "Accept in \(fix.lines.count) lines" : "Accept", dark: true) }
            }
            .buttonStyle(.plain)
        }
        .padding(20).background(.surface, in: .rect(cornerRadius: 28))
    }

    private func label(_ text: String, dark: Bool) -> some View {
        Text(text).type(16, .semibold).foregroundStyle(dark ? Color.white : .ink).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 48).background(dark ? Color.ink : .white, in: .rect(cornerRadius: 16)).contentShape(.rect)
    }
}
