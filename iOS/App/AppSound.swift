import AVFAudio
import SwiftUI

private struct SoundPreferences: DynamicProperty {
    @AppStorage("musicEnabled") var music = true
    @AppStorage("musicVolume") var volume = 0.35
    @AppStorage("effectsEnabled") var effects = true
}

struct SoundSettings: View {
    private var options = SoundPreferences()

    var body: some View {
        Section {
            Toggle("BGM", isOn: options.$music)
            if options.music {
                Slider(value: options.$volume, in: 0.05...1, step: 0.05) {
                    Text("BGMの音量")
                } minimumValueLabel: {
                    Image(systemName: "speaker.wave.1")
                } maximumValueLabel: {
                    Image(systemName: "speaker.wave.3")
                }
                .accessibilityValue(options.volume.formatted(.percent))
            }
            Toggle("効果音", isOn: options.$effects)
        } header: {
            Text("サウンド")
        } footer: {
            Text("撮影中はBGMが止まります。消音モードではBGMも効果音も鳴りません。")
        }
    }
}

struct SoundScene: ViewModifier {
    let browsing: Bool
    @EnvironmentObject private var sound: AppSound
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    private var options = SoundPreferences()

    init(browsing: Bool) {
        self.browsing = browsing
    }

    func body(content: Content) -> some View {
        let mix = SoundMix(active: phase == .active, browsing: browsing, music: options.music,
                           volume: options.volume, effects: options.effects, voiceOver: voiceOver)
        let center = NotificationCenter.default
        return content
            .onChange(of: mix, initial: true) { _, value in sound.update(value) }
            .onReceive(center.publisher(for: AVAudioSession.silenceSecondaryAudioHintNotification)) { note in
                guard let type = note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt else { return }
                sound.otherAudioChanged(playing: type == AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue)
            }
            .onReceive(center.publisher(for: AVAudioSession.interruptionNotification)) { note in
                guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
                let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                if type == AVAudioSession.InterruptionType.began.rawValue {
                    sound.interrupt()
                } else if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                    sound.update(mix)
                }
            }
            .onReceive(center.publisher(for: AVAudioSession.routeChangeNotification)) { note in
                if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ==
                    AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    sound.interrupt()
                }
            }
            .onReceive(center.publisher(for: AVAudioSession.mediaServicesWereResetNotification)) { _ in
                sound.reset(mix)
            }
    }
}

final class AppSound: ObservableObject, @unchecked Sendable {
    enum Cue: String, CaseIterable {
        case saved = "File", page = "Leaf", pinned = "Pin", completed = "Done"
    }

    private let queue = DispatchQueue(label: "Obotok.Sound", qos: .userInitiated)
    private var mix = SoundMix()
    private var sessionActive = false
    private var track: AVAudioPlayer?
    private var players: [Cue: AVAudioPlayer] = [:]
    private var fade: DispatchWorkItem?

    func update(_ value: SoundMix) {
        queue.async { self.apply(value) }
    }

    func play(_ cue: Cue) {
        queue.async { self.trigger(cue) }
    }

    func otherAudioChanged(playing: Bool) {
        queue.async {
            guard self.sessionActive else { return }
            self.setMusicGain(self.mix.musicGain(otherAudio: playing))
        }
    }

    func interrupt() {
        queue.async { self.stop() }
    }

    func reset(_ value: SoundMix) {
        queue.async {
            self.fade?.cancel()
            self.sessionActive = false
            self.track = nil
            self.players.removeAll()
            self.apply(value)
        }
    }

    private func player(_ name: String, _ ext: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Sounds") else {
            return nil
        }
        return try? AVAudioPlayer(contentsOf: url)
    }

    private func apply(_ value: SoundMix) {
        let preview = !mix.effects && value.effects
        mix = value
        guard mix.needsSession else { stop(); return }
        let session = AVAudioSession.sharedInstance()
        if !sessionActive {
            do {
                try session.setCategory(.ambient)
                try session.setActive(true)
                sessionActive = true
            } catch { return }
        }
        if mix.effects {
            for cue in Cue.allCases where players[cue] == nil {
                players[cue] = player(cue.rawValue, "wav")
                players[cue]?.prepareToPlay()
            }
            if preview { trigger(.saved) }
        } else {
            for player in players.values { player.stop() }
        }
        setMusicGain(mix.musicGain(otherAudio: session.secondaryAudioShouldBeSilencedHint))
    }

    private func setMusicGain(_ gain: Float) {
        fade?.cancel()
        fade = nil
        if gain == 0 {
            guard let track, track.isPlaying else { return }
            track.setVolume(0, fadeDuration: 0.22)
            let pause = DispatchWorkItem { track.pause() }
            fade = pause
            queue.asyncAfter(deadline: .now() + 0.24, execute: pause)
            return
        }
        if track == nil {
            track = player("WindowSeat", "m4a")
            track?.numberOfLoops = -1
        }
        guard let track else { return }
        if track.isPlaying {
            track.setVolume(gain, fadeDuration: 0.1)
        } else {
            track.volume = 0
            if track.play() { track.setVolume(gain, fadeDuration: 0.85) }
        }
    }

    private func trigger(_ cue: Cue) {
        guard sessionActive, mix.effectGain > 0, let player = players[cue], !player.isPlaying else { return }
        player.currentTime = 0
        player.volume = mix.effectGain
        player.play()
    }

    private func stop() {
        fade?.cancel()
        fade = nil
        track?.pause()
        for player in players.values { player.stop() }
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false)
            sessionActive = false
        }
    }
}
