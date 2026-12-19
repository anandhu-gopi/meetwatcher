// Runs a recording through the real engine on the Mac. usage: tryit <models/fluid> <audio> <speed> [names...]   with ENGLISH=1 for an English meeting, GEMMA=1 for notes by the model
import Foundation
import MeetCore
import MeetEngine

setvbuf(stdout, nil, _IOLBF, 0)
let a = CommandLine.arguments, models = URL(filePath: a[1]), speed = Double(a[3])!, names = Array(a.dropFirst(4))
let folder = FileManager.default.temporaryDirectory.appending(path: "tryit-\(UUID())")
let source = Recording(URL(filePath: a[2]), speed: speed)
var parts = Parts.standard(from: models.deletingLastPathComponent(), listening: source)!
if ProcessInfo.processInfo.environment["GEMMA"] == nil { parts.notes = nil }
let engine = LocalEngine(parts, folder: folder)
nonisolated(unsafe) var t = Date()
nonisolated func since() -> String { String(format: "%.1f s", -t.timeIntervalSinceNow) }
let language: SpokenLanguage = ProcessInfo.processInfo.environment["ENGLISH"] == nil ? .hindiAndEnglish : .english
print(await engine.languages())
try await engine.warmUp(for: language)
print("models ready after \(since())"); t = Date()
let id = try await engine.start(title: "", names: names, language: language)
Task { await source.finished(); print("— stop at \(since())"); t = Date(); await engine.stop() }
var loudest: Float = 0, writing = false
for await event in await engine.events(id) {
    switch event {
    case .line(let l) where l.isFinal && l.speaker == nil: print("\(since())  [\(l.start.clock)] \(l.display)")
    case .level(let x): loudest = max(loudest, x)
    case .line(let l) where !l.isFinal: print("\(since())     … \(l.display)")
    case .voice(let v, let late): print("\(since())  voice \(v), said \(String(format: "%.1f", late)) s ago")
    case .stage(let s): print("\(since())  stage \(s)")
    case .failed(let s, let why): print("FAILED \(s): \(why)"); exit(1)
    default: break
    }
    if case .summary(let s) = event {
        if s == "" { writing = true } else if writing { print("\(since())  summary \(s ?? "none")"); break }
    }
    if case .stage(.done) = event, ProcessInfo.processInfo.environment["GEMMA"] == nil { break }
}
print("loudest \(loudest)\n\n" + (try await engine.markdown(id)))
print("saved in \(folder.path)")
