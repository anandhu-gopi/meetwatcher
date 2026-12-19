import Testing
@testable import MeetCore

/// Twelve readings a second, as from the real microphone.
private func hear(_ levels: [Float]) -> (voice: [Double], isNear: Bool) {
    var meter = VoiceMeter()
    let voice = levels.enumerated().map { meter.hear($1, at: Double($0) / 12) }
    return (voice, meter.isNear)
}
private func sound(_ around: Float, seconds: Double) -> [Float] { (0..<Int(seconds * 12)).map { around + [0, 0.02, -0.02, 0.01][$0 % 4] } }

@Test func aHummingRoomIsNotAVoice() {
    #expect(hear(sound(0.4, seconds: 10)).voice.allSatisfy { $0 == 0 })
    #expect(hear(sound(0, seconds: 10)).voice.allSatisfy { $0 == 0 })
}

@Test func aQuietVoiceStandsOutFromTheHum() {
    let heard = hear(sound(0.36, seconds: 3) + sound(0.58, seconds: 2) + sound(0.36, seconds: 3))
    #expect(heard.voice[40..<58].allSatisfy { $0 > 0.5 })
    #expect(heard.voice.suffix(24).allSatisfy { $0 == 0 }, "calm again when they stop")
    #expect(heard.isNear)
}

@Test func aVoiceAcrossTheTableIsDistant() {
    let quiet = sound(0.1, seconds: 2)
    #expect(hear(quiet + sound(0.9, seconds: 3) + quiet + sound(0.4, seconds: 3)).isNear == false)
    #expect(hear(quiet + sound(0.9, seconds: 3) + quiet + sound(0.4, seconds: 3) + quiet + sound(0.9, seconds: 3)).isNear)
}
