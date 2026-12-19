import MeetCore
import MeetEngine
import SwiftUI

@main
struct MeetWatcherApp: App {
    @State private var model: MeetingModel

    init() {
        AppFont.register()
        let launch = UserDefaults.standard
        // `-play /path/meeting.wav` uses a recording instead of the mic, for the simulator.
        let played = launch.string(forKey: "play").map { Recording(URL(filePath: $0)) }
        if let resources = Bundle.main.resourceURL, let parts = Parts.standard(from: resources, listening: played ?? Microphone()), !launch.bool(forKey: "sample") {
            let model = MeetingModel(engine: LocalEngine(parts), isSample: false)
            _model = State(initialValue: model)
            // With `-auto Akash,Priya` nobody has to press anything: it starts with those names and stops when the recording ends.
            // Every build goes through this before it is handed over.
            if let played, let names = launch.string(forKey: "auto") {
                model.names = names.split(separator: ",").map(String.init)
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    model.start()
                    while model.screen != .live { try? await Task.sleep(for: .milliseconds(100)) }
                    await played.finished()
                    model.stop()
                }
            }
        } else {
            // `-sample YES` plays the sample meeting, `-speed 8` plays it faster, `-failures 1` shows the retry screen,
            // `-loading 20` shows the first launch on a new phone, `-thinking 30` how it looks while the notes model works.
            let speed = launch.double(forKey: "speed")
            let engine = FakeEngine(speed: speed > 0 ? speed : 1, failures: launch.integer(forKey: "failures"), loading: launch.double(forKey: "loading"),
                                    thinking: launch.object(forKey: "thinking") == nil ? 10 : launch.double(forKey: "thinking"))
            _model = State(initialValue: MeetingModel(engine: engine, isSample: true))
        }
    }

    var body: some Scene {
        WindowGroup { RootView().environment(model) }
    }
}
