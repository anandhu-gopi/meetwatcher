import Foundation

/// Tells a voice from the room. Microphones and rooms differ a lot: on a laptop the hum of a quiet room can be louder than
/// far-away speech elsewhere, so a sound only counts when it stands out from the quietest moments of the last 8 seconds.
public struct VoiceMeter {
    private var recent: [(time: TimeInterval, level: Double)] = []
    private var smooth: Double?, peak = 0.0, steady = 0.0
    /// As loud as the loudest voice lately, which is whoever carries the phone.
    public var isNear: Bool { steady > 0.55 }

    public init() {}

    /// 0 = only the room, 1 = the loudest voice lately.
    public mutating func hear(_ level: Float, at time: TimeInterval) -> Double {
        let passed = min(1, max(0, time - (recent.last?.time ?? time)))
        let now = (smooth ?? Double(level)) * 0.4 + Double(level) * 0.6
        smooth = now
        recent.append((time, now))
        recent.removeAll { $0.time < time - 8 }
        let room = recent.map(\.level).sorted()[recent.count / 10]
        peak = max(now, peak - passed * 0.01)
        let above = now - room - 0.07
        guard above > 0 else { return 0 }
        let voice = min(1, above / max(0.12, (peak - room) * 0.8 - 0.07))
        steady += (voice - steady) * (1 - exp(-max(0.05, passed) / 0.5))     // half a second, so it does not flip on every syllable
        return voice
    }
}
