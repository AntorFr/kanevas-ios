import AVFoundation
import XCTest
@testable import KanevasCore

/// The real `AVAudioEngine`, rendering into memory: what would come out of the speaker is measured. The sounds are made
/// here, constant levels rather than tones, so that a level is read sample by sample.
final class AudioEngineTests: XCTestCase {
    private static let rate = 48_000.0
    private var folder: URL!
    private var defaults: UserDefaults!
    private let suite = "AudioEngineTests"
    private var rendering: AVAudioEngine?
    private var enginesMade = 0
    private var clock = 0.0
    private var events: [BridgeMessage] = []
    private var audio: AudioEngine!
    private var board: SoundBoard!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2))
        audio = AudioEngine(now: { [unowned self] in clock }, prepare: { [unowned self] engine in
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 480)
            rendering = engine
            enginesMade += 1
        })
        board = SoundBoard(output: audio, media: { [unowned self] in folder.appendingPathComponent($0) }, defaults: defaults,
                           now: { [unowned self] in clock })
        board.onEvent = { [unowned self] in events.append($0) }
    }

    override func tearDown() {
        board = nil
        audio = nil
        rendering = nil
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes a sound whose level at each instant is `level(seconds)`; its name is its print, without an extension.
    private func sound(_ print: Character, seconds: Double, rate: Double = AudioEngineTests.rate, channels: AVAudioChannelCount = 2,
                       settings: [String: Any]? = nil, type: String = "wav", level: (Double) -> Float) throws -> String {
        let name = String(repeating: print, count: 64)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(buffer.frameLength) { buffer.floatChannelData![channel][frame] = level(Double(frame) / rate) }
        }
        let url = folder.appendingPathComponent(name + "." + type)
        try autoreleasepool { try AVAudioFile(forWriting: url, settings: settings ?? format.settings).write(from: buffer) }
        try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent(name))
        return name
    }

    private func start(_ media: String, id: String = "a", lane: SoundLane = .background, loops: Bool = false, gain: Double = 0,
                       fade: Double = 0) throws {
        _ = try board.take(BridgeMessage(type: "son", fields: [
            "ordre": .string("demarrer"), "id": .string(id), "media": .string(media), "nom": .string(id),
            "lecture": .string(lane.rawValue), "boucle": .bool(loops), "gain_db": .number(gain), "fondu": .number(fade)])).get()
        // Offline, rendering outruns the disk: the player gives silence until its first read is done, and starts late.
        Thread.sleep(forTimeInterval: 0.2)
    }

    private func order(_ name: String, _ fields: [String: JSONValue]) throws {
        _ = try board.take(BridgeMessage(type: "son", fields: fields.merging(["ordre": .string(name)]) { _, own in own })).get()
    }

    /// Renders by slices of 10 ms, the clock and the main queue following, and gives the left channel.
    private func render(_ seconds: Double) throws -> [Float] {
        var out: [Float] = []
        for _ in 0..<Int((seconds * 100).rounded()) {
            let engine = try XCTUnwrap(rendering)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 480))
            XCTAssertEqual(try engine.renderOffline(480, to: buffer), .success)
            out += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
            clock += 0.01
            RunLoop.main.run(until: Date() + 0.002)      // faster than the ear, never than the disk
            board.fadeOn()
        }
        return out
    }

    /// Mean level around an instant.
    private func level(_ samples: [Float], at seconds: Double) -> Double {
        let middle = Int(seconds * Self.rate)
        let window = samples[max(0, middle - 240)..<min(samples.count, middle + 240)]
        return Double(window.reduce(0, +)) / Double(window.count)
    }

    func testDecibelsComeOutAsLevels() throws {
        // -60, -20, 0 and above: the volume of a node stops at 1, the contract does not.
        for (gain, source, expected) in [(-60.0, Float(0.5), 0.0005), (-20, 0.5, 0.05), (0, 0.5, 0.5), (6, 0.1, 0.19953),
                                         (24, 0.01, 0.158489)] {
            let media = try sound("1", seconds: 1) { _ in source }
            try start(media, gain: gain)
            XCTAssertEqual(level(try render(0.5), at: 0.4), expected, accuracy: expected * 0.01, "\(gain) dB")
            try order("tout_couper", ["fondu": .integer(0)])
            try FileManager.default.removeItem(at: folder.appendingPathComponent(media))
        }
    }

    func testFadesAreLinear() throws {
        try start(sound("1", seconds: 5) { _ in 0.8 }, fade: 1)
        let rise = try render(1.5)
        for instant in [0.25, 0.5, 0.75] { XCTAssertEqual(level(rise, at: instant), 0.8 * instant, accuracy: 0.03, "\(instant) s") }
        XCTAssertEqual(level(rise, at: 1.4), 0.8, accuracy: 0.005)
        try order("arreter", ["id": .string("a"), "fondu": .integer(1)])
        let fall = try render(1.5)
        for instant in [0.25, 0.5, 0.75] { XCTAssertEqual(level(fall, at: instant), 0.8 * (1 - instant), accuracy: 0.03, "\(instant) s") }
        XCTAssertEqual(level(fall, at: 1.4), 0)
    }

    /// A ramp of 0.3 s, looped: a hole, or a sample lost or doubled at the join, would break it.
    func testALoopHasNoHole() throws {
        try start(sound("1", seconds: 0.3) { Float($0 + 0.1) }, loops: true)
        let out = try render(3)
        // The first join tells the delay of the chain; the nine others must follow it to the sample.
        let join = try XCTUnwrap((2_400..<out.count).first { out[$0] < out[$0 - 1] - 0.1 })
        XCTAssertEqual(join, 14_400, accuracy: 1_024)
        for frame in join..<out.count {
            let expected = 0.1 + Double((frame - join) % 14_400) / Self.rate
            if abs(Double(out[frame]) - expected) > 0.001 { return XCTFail("frame \(frame): \(out[frame]), expected \(expected)") }
        }
        XCTAssertEqual(events, [])
    }

    func testTheEndOfASoundIsToldAndItsNodesGo() throws {
        try start(sound("1", seconds: 0.5) { _ in 0.5 }, id: "alarme", lane: .effect)
        XCTAssertEqual(level(try render(0.4), at: 0.35), 0.5, accuracy: 0.005)
        XCTAssertEqual(events, [])
        _ = try render(0.4)
        XCTAssertEqual(events, [BridgeMessage(type: "son_fini", fields: ["id": .string("alarme")])])
        // Output, main mixer and three lanes.
        XCTAssertEqual(rendering?.attachedNodes.count, 5)
    }

    func testVolumesMultiplyAndTouchOnlyTheirLane() throws {
        let media = try sound("1", seconds: 5) { _ in 0.4 }
        try start(media, id: "fond", lane: .background)
        try start(media, id: "musique", lane: .music)
        XCTAssertEqual(level(try render(0.5), at: 0.4), 0.8, accuracy: 0.005)
        try order("volume", ["cible": .string("musique"), "volume": .number(0.25)])
        XCTAssertEqual(level(try render(0.5), at: 0.4), 0.5, accuracy: 0.005)
        try order("volume", ["cible": .string("general"), "volume": .number(0.5)])
        XCTAssertEqual(level(try render(0.5), at: 0.4), 0.25, accuracy: 0.005)
        try order("tout_couper", ["fondu": .integer(0), "lectures": .array([.string("fond")])])
        XCTAssertEqual(level(try render(0.5), at: 0.4), 0.05, accuracy: 0.005)
    }

    /// A call: silence while it lasts, then each sound where it was, not at its beginning.
    func testAfterAnInterruptionTheSoundGoesOnWhereItWas() throws {
        try start(sound("1", seconds: 4) { Float($0 / 5) })
        XCTAssertEqual(level(try render(1), at: 0.9), 0.18, accuracy: 0.005)
        interruption(.began)
        XCTAssertTrue(audio.interrupted)
        clock += 60
        interruption(.ended)
        XCTAssertFalse(audio.interrupted)
        XCTAssertEqual(enginesMade, 2)
        XCTAssertEqual(level(try render(1), at: 0.5), 0.3, accuracy: 0.005)
        XCTAssertEqual(events.map { $0.fields["interrompu"] }, [.bool(true), .bool(false)])
    }

    /// The system may never say that an interruption ended.
    func testComingBackToTheAppEndsAnInterruption() throws {
        try start(sound("1", seconds: 4) { _ in 0.5 }, loops: true)
        interruption(.began)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        RunLoop.main.run(until: Date() + 0.05)
        XCTAssertFalse(audio.interrupted)
        XCTAssertEqual(level(try render(0.5), at: 0.4), 0.5, accuracy: 0.005)
    }

    /// The second screen: the engine stops itself and says that its output changed.
    func testANewOutputDoesNotStopTheSound() throws {
        try start(sound("1", seconds: 4) { Float($0 / 5) }, loops: true)
        _ = try render(1)
        rendering?.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: rendering)
        RunLoop.main.run(until: Date() + 0.05)
        XCTAssertEqual(enginesMade, 2)
        XCTAssertEqual(level(try render(1), at: 0.5), 0.3, accuracy: 0.005)
        XCTAssertEqual(events, [])
    }

    func testAfterFiveSecondsOfSilenceTheEngineIsGivenBack() throws {
        let media = try sound("1", seconds: 1) { _ in 0.5 }
        try start(media)
        try order("tout_couper", ["fondu": .integer(0)])
        weak var former = rendering
        rendering = nil
        XCTAssertNotNil(former)
        RunLoop.main.run(until: Date() + 5.5)
        XCTAssertNil(former)
        try start(media)
        XCTAssertEqual(enginesMade, 2)
        XCTAssertEqual(level(try render(0.5), at: 0.4), 0.5, accuracy: 0.005)
    }

    /// Media are filed under their print, without an extension. The system cannot write MP3 nor Ogg: see `docs/tests.md`.
    func testCommonFormatsPlayWithoutAnExtension() throws {
        let formats: [(Character, String, [String: Any], Double, AVAudioChannelCount)] = [
            ("1", "wav", [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 22_050, AVNumberOfChannelsKey: 1,
                          AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false], 22_050, 1),
            ("2", "m4a", [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2], 44_100, 2),
            ("3", "flac", [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2], 44_100, 2),
        ]
        for (print, type, settings, rate, channels) in formats {
            let media = try sound(print, seconds: 2, rate: rate, channels: channels, settings: settings, type: type) {
                0.5 * Float(sin($0 * 2 * .pi * 440))
            }
            try start(media)
            let out = try render(1)[24_000...]
            XCTAssertEqual(sqrt(out.reduce(0) { $0 + $1 * $1 } / Float(out.count)), 0.5 / Float(2).squareRoot(), accuracy: 0.01, type)
            try order("tout_couper", ["fondu": .integer(0)])
        }
    }

    func testBytesThatAreNotASoundAreRefused() throws {
        let media = String(repeating: "9", count: 64)
        try Data(repeating: 7, count: 4_000).write(to: folder.appendingPathComponent(media))
        XCTAssertThrowsError(try start(media)) { XCTAssertEqual($0 as? BridgeRefusal, .unreadableSound) }
        try Data().write(to: folder.appendingPathComponent(media))
        XCTAssertThrowsError(try start(media)) { XCTAssertEqual($0 as? BridgeRefusal, .unreadableSound) }
    }

    private func interruption(_ type: AVAudioSession.InterruptionType) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
        RunLoop.main.run(until: Date() + 0.05)
    }
}
