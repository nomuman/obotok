struct SoundMix: Equatable {
    var active = false
    var browsing = false
    var music = true
    var volume = 0.35
    var effects = true
    var voiceOver = false

    var needsSession: Bool { active && (effects || (music && browsing && !voiceOver)) }

    func musicGain(otherAudio: Bool) -> Float {
        guard active, browsing, music, !voiceOver, !otherAudio else { return 0 }
        return Float(min(1, max(0, volume)))
    }

    var effectGain: Float {
        guard active, effects else { return 0 }
        return voiceOver ? 0.32 : 0.68
    }
}
