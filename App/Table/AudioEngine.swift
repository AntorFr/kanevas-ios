import AVFoundation
import UIKit
import KanevasCore

/// Plays the table's sounds outside the web view (AD-table-7), so that they go on when the iPad is locked: one player per
/// sound, one mixer per way of playing, read from the disk as they play. Main thread only.
///
/// The system stops an `AVAudioEngine` whenever it likes: a call, a screen plugged in, its audio service restarted. There
/// is one answer to all of them: throw the engine away, build a new one, and take every sound up where it was.
final class AudioEngine: SoundOutput {
    private(set) var interrupted = false
    var onInterruption: (() -> Void)?

    /// Silence after which the engine and the audio session are given back, for the battery.
    private static let rest: TimeInterval = 5

    private let now: () -> TimeInterval
    private let prepare: ((AVAudioEngine) throws -> Void)?
    /// nil at rest and while the audio is taken away.
    private var engine: AVAudioEngine?
    private var lanes: [SoundLane: AVAudioMixerNode] = [:]
    private var volumes: [SoundVolume: Float] = [:]
    /// What plays, or waits for the audio to come back.
    private var voices: [Voice] = []
    private var silentSince: TimeInterval?
    private var observers: [NSObjectProtocol] = []

    /// - Parameter prepare: called on each new engine before it starts. The tests turn it to offline rendering there; the
    ///   audio session of the device is then left alone.
    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         prepare: ((AVAudioEngine) throws -> Void)? = nil) {
        self.now = now
        self.prepare = prepare
        observe(AVAudioSession.interruptionNotification) { engine, info in
            let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            if type == .began { engine.lose() } else if engine.interrupted { engine.recover() }
        }
        // An interruption may begin and never be said to end.
        observe(UIApplication.didBecomeActiveNotification) { engine, _ in if engine.interrupted { engine.recover() } }
        observe(AVAudioSession.mediaServicesWereResetNotification) { engine, _ in engine.recover() }
        // A new output, of another rate or channel count (the second screen). The engine has stopped itself.
        observe(.AVAudioEngineConfigurationChange) { engine, _ in
            if let current = engine.engine, !current.isRunning { engine.recover() }
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Always one turn of the main queue later: an engine torn down inside its own notification can deadlock (AVAudioEngine.h).
    private func observe(_ name: Notification.Name, _ act: @escaping (AudioEngine, [AnyHashable: Any]?) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
            DispatchQueue.main.async { if let self { act(self, note.userInfo) } }
        })
    }

    func setVolume(_ value: Double, of target: SoundVolume) {
        volumes[target] = Float(value)
        applyVolumes()
    }

    private func applyVolumes() {
        engine?.mainMixerNode.outputVolume = volumes[.general] ?? 1
        for (lane, mixer) in lanes { mixer.outputVolume = SoundVolume(rawValue: lane.rawValue).flatMap { volumes[$0] } ?? 1 }
    }

    func voice(for file: URL, lane: SoundLane, loops: Bool) throws -> SoundVoice {
        let audio = try AVAudioFile(forReading: file)
        guard audio.length > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return Voice(file: audio, lane: lane, loops: loops, owner: self)
    }

    // MARK: The engine

    fileprivate func add(_ voice: Voice) throws {
        voices.append(voice)
        silentSince = nil
        if let engine, engine.isRunning, let mixer = lanes[voice.lane] {
            return voice.connect(to: mixer, in: engine, at: now())
        }
        do { try build() } catch where interrupted {
            // It waits, like the others.
        } catch {
            voices.removeAll { $0 === voice }
            if !voices.isEmpty { lose() }      // the others lost their engine too
            throw error
        }
    }

    fileprivate func forget(_ voice: Voice) {
        voices.removeAll { $0 === voice }
        guard voices.isEmpty, engine != nil else { return }
        let silence = now()
        silentSince = silence
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rest) { [weak self] in
            guard let self, self.silentSince == silence, self.voices.isEmpty else { return }
            self.tearDown()
            if self.prepare == nil {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    private func build() throws {
        tearDown()
        if prepare == nil {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            // By default iOS 17 and later may pause what plays when an output goes away: the television unplugged must
            // not stop the table's music.
            if #available(iOS 17.0, *) { try? session.setPrefersInterruptionOnRouteDisconnect(false) }
            try session.setActive(true)
        }
        let engine = AVAudioEngine()
        try prepare?(engine)
        // Stereo whatever the output is: `Voice.applyLevel` counts on it.
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let stereo = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48_000, channels: 2)
        for lane in SoundLane.allCases {
            let mixer = AVAudioMixerNode()
            engine.attach(mixer)
            engine.connect(mixer, to: engine.mainMixerNode, format: stereo)
            lanes[lane] = mixer
        }
        self.engine = engine
        applyVolumes()
        do { try engine.start() } catch {
            tearDown()
            throw error
        }
        for voice in voices { if let mixer = lanes[voice.lane] { voice.connect(to: mixer, in: engine, at: now()) } }
        say(interrupted: false)
    }

    private func tearDown() {
        voices.forEach { $0.disconnect(at: now()) }
        engine?.stop()
        engine = nil
        lanes = [:]
    }

    /// The system took the audio away.
    private func lose() {
        tearDown()
        say(interrupted: true)
    }

    /// Takes the audio back; if the system still refuses it, the sounds wait for the next occasion.
    private func recover() {
        if voices.isEmpty {
            tearDown()
            return say(interrupted: false)
        }
        do { try build() } catch { lose() }
    }

    private func say(interrupted value: Bool) {
        guard interrupted != value else { return }
        interrupted = value
        onInterruption?()
    }
}

/// One sound of the engine. It outlives the nodes that play it: they are made again with each new engine.
private final class Voice: SoundVoice {
    let lane: SoundLane
    var onEnd: (() -> Void)?
    var level = 1.0 { didSet { applyLevel() } }

    private let file: AVAudioFile
    private let loops: Bool
    private weak var owner: AudioEngine?
    private var player: AVAudioPlayerNode?
    private var booster: AVAudioUnitEQ?
    /// Where the player started in the file, and when.
    private var position: AVAudioFramePosition = 0
    private var startedAt: TimeInterval = 0

    init(file: AVAudioFile, lane: SoundLane, loops: Bool, owner: AudioEngine) {
        self.file = file
        self.lane = lane
        self.loops = loops
        self.owner = owner
    }

    func play() throws { try owner?.add(self) }

    func stop() {
        onEnd = nil
        disconnect(at: startedAt)
        owner?.forget(self)
    }

    func connect(to mixer: AVAudioMixerNode, in engine: AVAudioEngine, at now: TimeInterval) {
        guard position < file.length else {      // it ended while the audio was away
            return DispatchQueue.main.async { [weak self] in self?.onEnd?() }
        }
        let player = AVAudioPlayerNode()
        let booster = AVAudioUnitEQ(numberOfBands: 0)
        engine.attach(player)
        engine.attach(booster)
        engine.connect(player, to: booster, format: file.processingFormat)
        engine.connect(booster, to: mixer, format: file.processingFormat)
        self.player = player
        self.booster = booster
        startedAt = now
        applyLevel()
        schedule(from: position, on: player, offline: engine.isInManualRenderingMode)
        if loops {
            // Two passes ahead and two seconds at least: the next one is asked for on the main thread, which may be busy.
            let passes = min(max(2, Int((2 * file.processingFormat.sampleRate / Double(file.length)).rounded(.up))), 200)
            for _ in 1..<passes { schedule(from: 0, on: player, offline: engine.isInManualRenderingMode) }
        }
        player.play()
    }

    /// Lets the nodes go and remembers where the sound was.
    func disconnect(at now: TimeInterval) {
        guard let player, let booster else { return }
        self.player = nil
        self.booster = nil
        position += AVAudioFramePosition(max(0, now - startedAt) * file.processingFormat.sampleRate)
        if loops { position %= file.length }
        player.stop()
        player.engine?.detach(player)
        booster.engine?.detach(booster)
    }

    private func schedule(from start: AVAudioFramePosition, on player: AVAudioPlayerNode, offline: Bool) {
        // The end of a sound is when it was heard, latency included (long over AirPlay); a loop only needs its next pass.
        let mark: AVAudioPlayerNodeCompletionCallbackType = loops ? .dataConsumed : offline ? .dataRendered : .dataPlayedBack
        player.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil,
                               completionCallbackType: mark) { [weak self, weak player] _ in
            // Also called when the player is stopped, and never on the main thread.
            DispatchQueue.main.async {
                guard let self, let player, self.player === player else { return }
                if self.loops { self.schedule(from: 0, on: player, offline: offline) } else { self.onEnd?() }
            }
        }
    }

    /// The volume of a node stops at 1: what is above goes through the booster, whose reach is the contract's 24 dB.
    private func applyLevel() {
        // A mixer lays one channel at 1/√2 on each side; the site, which measures the sounds, plays it whole on both.
        let level = file.processingFormat.channelCount == 1 ? self.level * 2.0.squareRoot() : self.level
        player?.volume = Float(min(level, 1))
        booster?.globalGain = level > 1 ? Float(min(20 * log10(level), 24)) : 0
    }
}
