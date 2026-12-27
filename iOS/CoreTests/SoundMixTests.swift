import XCTest
@testable import ObotokLogic

final class SoundMixTests: XCTestCase {
    func testCaptureKeepsSaveCueButMutesMusic() {
        let mix = SoundMix(active: true)
        XCTAssertTrue(mix.needsSession)
        XCTAssertEqual(mix.musicGain(otherAudio: false), 0)
        XCTAssertGreaterThan(mix.effectGain, 0)
    }

    func testControlsAreIndependent() {
        var mix = SoundMix(active: true, browsing: true, volume: 0.55)
        mix.effects = false
        XCTAssertEqual(mix.musicGain(otherAudio: false), 0.55)
        XCTAssertEqual(mix.effectGain, 0)
        mix.music = false
        XCTAssertFalse(mix.needsSession)
        mix.effects = true
        XCTAssertEqual(mix.musicGain(otherAudio: false), 0)
        XCTAssertGreaterThan(mix.effectGain, 0)
    }

    func testMusicYieldsToOtherAudioAndVoiceOver() {
        var mix = SoundMix(active: true, browsing: true)
        XCTAssertEqual(mix.musicGain(otherAudio: true), 0)
        XCTAssertGreaterThan(mix.musicGain(otherAudio: false), 0)
        let regular = mix.effectGain
        mix.voiceOver = true
        XCTAssertEqual(mix.musicGain(otherAudio: false), 0)
        XCTAssertLessThan(mix.effectGain, regular)
    }

    func testInactiveSceneReleasesSessionAndSilencesEverything() {
        let mix = SoundMix(browsing: true)
        XCTAssertFalse(mix.needsSession)
        XCTAssertEqual(mix.musicGain(otherAudio: false), 0)
        XCTAssertEqual(mix.effectGain, 0)
    }
}
