#if MODULE_VOICE
import AVFAudio
import Foundation
import Observation
import os

/// Plays a recording. The real one is an `AVAudioPlayer`, and the tests' is scripted.
protocol VoiceAudioPlayer: AnyObject {
    var duration: TimeInterval { get }
    var time: TimeInterval { get set }
    var rate: Float { get set }
    var isPlaying: Bool { get }
    /// False when the system would not start the sound, such as during a call.
    func play() -> Bool
    func pause()
}

/// One recording being played: play and pause, skip back, the speed, and the phrase being spoken.
@Observable
final class VoicePlayback {
    /// Seconds that Skip Back goes.
    static let skip: TimeInterval = 15
    /// The speeds the menu offers.
    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    private(set) var isPlaying = false
    private(set) var time: TimeInterval = 0
    private(set) var speed: Float = 1
    /// True after the system refused to play, so the screen can say so.
    private(set) var couldNotPlay = false
    let duration: TimeInterval
    /// The words of the recording. They may arrive while the screen is open.
    var transcript: VoiceTranscript?

    @ObservationIgnored private let player: any VoiceAudioPlayer

    init(player: any VoiceAudioPlayer, transcript: VoiceTranscript?) {
        self.player = player
        self.transcript = transcript
        duration = player.duration
    }

    /// The phrase being spoken, when the device gave times.
    var phrase: Int? { transcript?.phraseIndex(at: time) }

    func toggle() {
        if isPlaying {
            player.pause()
            refresh()
        } else {
            // From the end, it plays from the beginning.
            if time >= duration { player.time = 0 }
            player.rate = speed
            couldNotPlay = !player.play()
            refresh()
        }
    }

    func skipBack() {
        player.time = max(0, player.time - Self.skip)
        refresh()
    }

    func seek(to seconds: TimeInterval) {
        player.time = min(max(0, seconds), duration)
        refresh()
    }

    func setSpeed(_ next: Float) {
        speed = next
        player.rate = next
    }

    func stop() {
        player.pause()
        refresh()
    }

    /// Reads the player's state. The screen calls it a few times a second while it plays, and after a call or a route change
    /// stopped the sound without telling it.
    func refresh() {
        time = player.time
        isPlaying = player.isPlaying
    }
}

/// An `AVAudioPlayer`, with the session set to play.
final class DevicePlayer: VoiceAudioPlayer {
    private let player: AVAudioPlayer
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "voice")

    init?(file: URL) {
        do {
            player = try AVAudioPlayer(contentsOf: file)
        } catch {
            Self.log.error("Open recording to play failed. \(error.localizedDescription, privacy: .private)")
            return nil
        }
        player.enableRate = true
        player.prepareToPlay()
    }

    var duration: TimeInterval { player.duration }

    var time: TimeInterval {
        get { player.currentTime }
        set { player.currentTime = newValue }
    }

    var rate: Float {
        get { player.rate }
        set { player.rate = newValue }
    }

    var isPlaying: Bool { player.isPlaying }

    func play() -> Bool {
        #if !os(macOS)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            Self.log.error("Play session failed. \(error.localizedDescription, privacy: .private)")
            return false
        }
        #endif
        return player.play()
    }

    func pause() {
        player.pause()
        #if !os(macOS)
        // Other apps' sound comes back.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
#endif
