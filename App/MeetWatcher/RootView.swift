import MeetCore
import Network
import SwiftUI

struct RootView: View {
    @Environment(MeetingModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            TopBar().padding(.horizontal, 24)
            ZStack {
                if let meeting = model.meeting, model.screen == .notes {
                    NotesView(meeting: meeting).transition(.opacity)
                } else {
                    DotsAboveWords(fills: model.screen == .work) {
                        DotField(mode: dots, pulse: model.pulse, field: model.dots)
                        VStack(spacing: 0) {
                            switch model.screen {
                            case .home: HomeView()
                            case .live: LiveView()
                            case .failed: FailedView()
                            case .work, .notes: WorkView()
                            }
                        }
                        .padding(.horizontal, 24).padding(.bottom, 12)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: model.screen == .notes)
        }
        .overlay { if let start = model.landing { DotsBecomeText(field: model.dots, start: start) } }
        .foregroundStyle(.ink)
        .background(.white)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.impact, trigger: model.screen)
        .onChange(of: model.isWorking) { _, working in UIApplication.shared.isIdleTimerDisabled = working }
        .alert(model.problem ?? "", isPresented: Binding { model.problem != nil } set: { if !$0 { model.problem = nil } }) { Button("OK") {} }
        .alert("The microphone is off for MeetWatcher", isPresented: $model.isMicOff) {
            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Not now", role: .cancel) {}
        } message: { Text("Turn it on in Settings to record. Recordings never leave this phone.") }
    }

    private var dots: DotField.Mode {
        switch model.screen {
        case .home, .notes: .idle
        case .live: .live
        case .failed: .stopped
        case .work where model.isWriting: .making(model.writing)
        case .work:
            switch model.meeting?.stage {
            case .labellingSpeakers: .voices
            case .writingNotes: .writing
            case .checkingNotes: .checking
            default: model.pulse.voices > 1 ? .voices : .idle       // the voices stay apart after Stop
            }
        }
    }
}

/// The words get the height they need and the dots shrink to fit, which small iPhones and the keyboard need.
private struct DotsAboveWords: Layout {
    let fills: Bool         // while the notes are made, the dots take all the room there is

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let words = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: 0)).height
        let room = bounds.height - words, dots = room < 90 ? 0 : fills ? room : min(330, room)   // smaller than that is only a speck
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: dots))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + dots), proposal: ProposedViewSize(width: bounds.width, height: bounds.height - dots))
    }
}

private struct TopBar: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        HStack(spacing: 4) {
            if model.screen == .home {
                Text("MeetWatcher").type(18, .semibold, tracking: -0.4)
                Spacer()
            }
            OfflineBadge()
            if model.screen != .home { Spacer() }
            if [.notes, .failed].contains(model.screen), let meeting = model.meeting {
                Group {
                    if model.screen == .notes { ShareLink(item: meeting.markdown(), subject: Text(meeting.heading), preview: SharePreview(meeting.heading)) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                        .accessibilityLabel(meeting.stage == .done ? "Share notes" : "Share transcript") }
                    Button { model.goHome() } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                        .accessibilityLabel("New meeting")
                }
                .font(.system(size: 19, weight: .medium)).tint(.ink).padding(.trailing, -10)
            }
        }
        .frame(height: 44)
    }
}

/// Only reads the phone's connection state. The app has no code that can send anything, so the count is always 0.
struct OfflineBadge: View {
    @State private var isOffline = true

    var body: some View {
        HStack(spacing: 8) {
            Circle().strokeBorder(.dots, lineWidth: isOffline ? 4 : 1.5).frame(width: 8, height: 8)
            Text(isOffline ? "Offline · 0 bytes sent" : "Online · 0 bytes sent").mono().foregroundStyle(.soft).lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
        .task { for await path in NWPathMonitor() { isOffline = path.status != .satisfied } }
    }
}
