import Foundation

/// One sound, ready to play or playing.
public protocol SoundVoice: AnyObject {
    /// Linear level, 0 to 10^(24/20): the gain of the sound times its fade. The volumes of the device are apart.
    var level: Double { get set }
    /// Called on the main thread when a sound that does not loop was heard to its end; never after `stop()`.
    var onEnd: (() -> Void)? { get set }
    /// - Throws: when nothing can be played on this device. During an interruption it does not throw: the sound waits.
    func play() throws
    func stop()
}

/// What makes the sound: `AudioEngine` in the app, a double in the tests. Main thread only.
public protocol SoundOutput: AnyObject {
    /// The system took the audio away (a call, another app). The output takes it back by itself.
    var interrupted: Bool { get }
    /// Called on the main thread when `interrupted` changed.
    var onInterruption: (() -> Void)? { get set }
    /// - Throws: when the bytes cannot be decoded.
    func voice(for file: URL, lane: SoundLane, loops: Bool) throws -> SoundVoice
    func setVolume(_ value: Double, of target: SoundVolume)
}

/// What plays at the table (AD-table-7): carries out the orders of the page, fades, and tells the page what happens by
/// itself. It decides nothing: which sound replaces which is the page's business. Main thread only.
public final class SoundBoard {
    /// Events for the page (`son_fini`, `son_etat`).
    public var onEvent: ((BridgeMessage) -> Void)?

    private let output: SoundOutput
    private let media: (String) -> URL?
    private let defaults: UserDefaults
    private let now: () -> TimeInterval
    /// In the order they were started, the ones fading out included.
    private var sounds: [Sound] = []
    private var volumes: [SoundVolume: Double] = [:]
    private var timer: Timer?

    /// - Parameters:
    ///   - media: the file of a medium, by its SHA-256 print; nil when it is not on the device.
    ///   - defaults: where the four volumes are kept: they belong to the device, not to the session.
    public init(output: SoundOutput, media: @escaping (String) -> URL?, defaults: UserDefaults = .standard,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.output = output
        self.media = media
        self.defaults = defaults
        self.now = now
        for target in SoundVolume.allCases {
            let kept = defaults.object(forKey: Self.key(target)) as? Double ?? 1
            volumes[target] = kept
            output.setVolume(kept, of: target)
        }
        output.onInterruption = { [weak self] in self?.tellState() }
    }

    deinit { timer?.invalidate() }

    /// Carries out one message `son` and gives its reply.
    public func take(_ message: BridgeMessage) -> Result<JSONValue, BridgeRefusal> {
        do {
            switch try SoundOrder(message) {
            case .start(let order): try start(order)
            case .stop(let id, let fade): sounds.filter { $0.order.id == id }.forEach { leave($0, over: fade) }
            case .gain(let id, let decibels, let fade): setGain(id, decibels, over: fade)
            case .cut(let lanes, let fade): sounds.filter { lanes.contains($0.order.lane) }.forEach { leave($0, over: fade) }
            case .volume(let target, let value): setVolume(value, of: target)
            case .state: return .success(.object(state))
            }
            return .success(.object(["ok": .bool(true)]))
        } catch {
            return .failure(error as? BridgeRefusal ?? .failed)
        }
    }

    // MARK: Orders

    private func start(_ order: SoundStart) throws {
        guard let file = media(order.media) else { throw BridgeRefusal.missingMedium }
        guard let voice = try? output.voice(for: file, lane: order.lane, loops: order.loops) else {
            throw BridgeRefusal.unreadableSound
        }
        let sound = Sound(order: order, voice: voice, start: now())
        voice.level = sound.fade.level(at: now())
        voice.onEnd = { [weak self, weak sound] in
            if let sound { self?.ended(sound) }
        }
        try voice.play()
        // Restarted: the former one goes at once, also when it was fading out. Only now: a refusal leaves it playing.
        sounds.filter { $0.order.id == order.id }.forEach(remove)
        sounds.append(sound)
        fadeOn()
    }

    private func setGain(_ id: String, _ decibels: Double, over fade: Double) {
        for sound in sounds where sound.order.id == id && !sound.leaving {
            sound.decibels = decibels
            sound.turn(to: Sound.factor(decibels), over: fade, at: now())
        }
        fadeOn()
    }

    private func setVolume(_ value: Double, of target: SoundVolume) {
        volumes[target] = value
        defaults.set(value, forKey: Self.key(target))
        output.setVolume(value, of: target)
    }

    private static func key(_ target: SoundVolume) -> String { "table.son.volume.\(target.rawValue)" }

    /// Fades a sound out and forgets it. One already leaving only ever leaves sooner.
    private func leave(_ sound: Sound, over fade: Double) {
        if sound.leaving && sound.fade.end <= now() + fade { return }
        sound.leaving = true
        sound.turn(to: 0, over: fade, at: now())
        fadeOn()
    }

    // MARK: Fades

    /// Applies the levels of this instant, removes what has faded out, and keeps the timer only while something moves.
    /// The levels follow the clock, not the number of ticks: a late tick catches up.
    func fadeOn() {
        let instant = now()
        for sound in sounds {
            sound.voice.level = sound.fade.level(at: instant)
            if sound.leaving && sound.fade.end <= instant { remove(sound) }
        }
        if !sounds.contains(where: { $0.fade.end > instant }) {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let ticks = Timer(timeInterval: 1.0 / 50, repeats: true) { [weak self] _ in self?.fadeOn() }
            RunLoop.main.add(ticks, forMode: .common)
            timer = ticks
        }
    }

    private func remove(_ sound: Sound) {
        sound.voice.stop()
        sounds.removeAll { $0 === sound }
    }

    // MARK: What the page is told

    private func ended(_ sound: Sound) {
        guard sounds.contains(where: { $0 === sound }) else { return }
        remove(sound)
        guard !sound.leaving else { return }      // the page asked for its end, and no longer counts it
        onEvent?(BridgeMessage(type: "son_fini", fields: ["id": .string(sound.order.id)]))
    }

    private func tellState() { onEvent?(BridgeMessage(type: "son_etat", fields: state)) }

    /// A sound fading out no longer plays for the page.
    private var state: [String: JSONValue] {
        ["sons": .array(sounds.filter { !$0.leaving }.map(\.json)),
         "volumes": .object(Dictionary(uniqueKeysWithValues: volumes.map { ($0.key.rawValue, .number($0.value)) })),
         "interrompu": .bool(output.interrupted)]
    }

    /// A linear ramp of the level.
    private struct Fade {
        let from: Double
        let to: Double
        let start: TimeInterval
        let end: TimeInterval

        func level(at instant: TimeInterval) -> Double {
            guard instant < end else { return to }
            return from + (to - from) * max(0, instant - start) / (end - start)
        }
    }

    private final class Sound {
        let order: SoundStart
        let voice: SoundVoice
        var decibels: Double
        var fade: Fade
        var leaving = false

        init(order: SoundStart, voice: SoundVoice, start: TimeInterval) {
            self.order = order
            self.voice = voice
            decibels = order.decibels
            fade = Fade(from: 0, to: Self.factor(order.decibels), start: start, end: start + order.fade)
        }

        static func factor(_ decibels: Double) -> Double { pow(10, decibels / 20) }

        func turn(to level: Double, over length: Double, at instant: TimeInterval) {
            fade = Fade(from: fade.level(at: instant), to: level, start: instant, end: instant + length)
        }

        var json: JSONValue {
            .object(["id": .string(order.id), "media": .string(order.media), "nom": .string(order.name),
                     "lecture": .string(order.lane.rawValue), "boucle": .bool(order.loops), "gain_db": .number(decibels)])
        }
    }
}
