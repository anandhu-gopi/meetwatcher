// Runs the iPhone models over the test set. usage: score <testset> <models/fluid> speech|speakers
import AVFoundation
import CoreML
import Foundation
import NemotronKit

struct Clip: Decodable { let id: String }
struct Truth: Decodable { let speech: [Clip]; let sessions: [Clip] }
struct Turn: Encodable { let start: Float, end: Float, speaker: Int }
setvbuf(stdout, nil, _IOLBF, 0)
let a = CommandLine.arguments, set = URL(fileURLWithPath: a[1]), models = URL(fileURLWithPath: a[2])
let truth = try JSONDecoder().decode(Truth.self, from: Data(contentsOf: set.appendingPathComponent("truth.json")))
func samples(_ path: String) throws -> [Float] {
    let f = try AVAudioFile(forReading: set.appendingPathComponent(path)), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    precondition(f.processingFormat.sampleRate == 16000 && f.processingFormat.channelCount == 1)
    try f.read(into: b); return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
}
func save<T: Encodable>(_ x: T, _ name: String) throws { try JSONEncoder().encode(x).write(to: set.appendingPathComponent("out/\(name).json")) }
var t = Date(), audio = 0.0
if a[3] == "speech" {
    let m = StreamingNemotronMultilingualAsrManager(); try await m.loadModels(from: models.appendingPathComponent("asr")); await m.setLanguage("hi-IN")
    print("loaded in \(Int(-t.timeIntervalSinceNow))s, language id \(await m.promptId())"); t = Date(); var out: [String: String] = [:]
    for (i, c) in truth.speech.enumerated() {
        let s = try samples("audio/speech/\(c.id).wav"); audio += Double(s.count) / 16000
        await m.reset(); _ = try await m.process(samples: s); out[c.id] = try await m.finish()
        if i < 3 { print(out[c.id]!) }
    }
    try save(out, "speech_iphone-nemotron-live")
} else {
    let cfg = Nemotron3Config.preset(named: "c128-split-w8a8")!
    let d = Nemotron3Diarizer(config: cfg, models: try await Nemotron3Models.load(config: cfg, directory: models.appendingPathComponent("diar"), computeUnits: .cpuAndNeuralEngine))
    print("loaded in \(Int(-t.timeIntervalSinceNow))s"); t = Date(); var out: [String: [Turn]] = [:]
    for c in truth.sessions {
        let s = try samples("audio/sessions/\(c.id).wav"); audio += Double(s.count) / 16000
        let r = try d.processComplete(s)
        out[c.id] = Nemotron3Diarizer.segments(probabilities: r.probabilities, frameCount: r.frameCount).map { Turn(start: $0.startSeconds, end: $0.endSeconds, speaker: $0.speakerIndex) }
    }
    try save(out, "speakers_iphone-nemotron")
}
print(String(format: "%.0f s of audio in %.1f s = %.0fx real time", audio, -t.timeIntervalSinceNow, audio / -t.timeIntervalSinceNow))
