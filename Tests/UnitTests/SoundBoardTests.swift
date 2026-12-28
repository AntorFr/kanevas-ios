import XCTest
@testable import KanevasCore

/// The messages `son` of the contract, one by one, on a simulated engine and a simulated clock.
final class SoundBoardTests: XCTestCase {
    private final class FakeVoice: SoundVoice {
        let file: URL, lane: SoundLane, loops: Bool
        var level = -1.0
        var onEnd: (() -> Void)?
        var playing = false
        var refuses = false
        init(file: URL, lane: SoundLane, loops: Bool) { self.file = file; self.lane = lane; self.loops = loops }
        func play() throws {
            if refuses { throw CocoaError(.featureUnsupported) }
            playing = true
        }
        func stop() { playing = false; onEnd = nil }
    }

    private final class FakeOutput: SoundOutput {
        var interrupted = false { didSet { onInterruption?() } }
        var onInterruption: (() -> Void)?
        var voices: [FakeVoice] = []
        var volumes: [SoundVolume: Double] = [:]
        var refuses = false
        func voice(for file: URL, lane: SoundLane, loops: Bool) throws -> SoundVoice {
            if file.lastPathComponent == String(repeating: "b", count: 64) { throw CocoaError(.fileReadCorruptFile) }
            let voice = FakeVoice(file: file, lane: lane, loops: loops)
            voice.refuses = refuses
            voices.append(voice)
            return voice
        }
        func setVolume(_ value: Double, of target: SoundVolume) { volumes[target] = value }
    }

    private let output = FakeOutput()
    private var clock = 100.0
    private var events: [BridgeMessage] = []
    private var defaults: UserDefaults!
    private let suite = "SoundBoardTests"
    private lazy var board = makeBoard()

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func makeBoard() -> SoundBoard {
        let board = SoundBoard(output: output, media: { print in
            print == String(repeating: "a", count: 64) ? nil : URL(fileURLWithPath: "/media/" + print)
        }, defaults: defaults, now: { [unowned self] in clock })
        board.onEvent = { [unowned self] in events.append($0) }
        return board
    }

    private func send(_ order: String, _ fields: [String: JSONValue] = [:]) -> Result<JSONValue, BridgeRefusal> {
        board.take(BridgeMessage(type: "son", fields: fields.merging(["ordre": .string(order)]) { _, own in own }))
    }

    @discardableResult
    private func start(_ id: String, lane: String = "fond", loops: Bool = true, gain: Double = 0, fade: Double = 0,
                       media: Character = "c") -> Result<JSONValue, BridgeRefusal> {
        send("demarrer", ["id": .string(id), "media": .string(String(repeating: media, count: 64)), "nom": .string(id),
                          "lecture": .string(lane), "boucle": .bool(loops), "gain_db": .number(gain), "fondu": .number(fade)])
    }

    private func after(_ seconds: Double) { clock += seconds; board.fadeOn() }

    private func playingIds() -> [String] {
        guard case .success(.object(let state)) = send("etat"), case .array(let sounds)? = state["sons"] else { return ["?"] }
        return sounds.map { if case .object(let sound) = $0, case .string(let id)? = sound["id"] { return id } else { return "?" } }
    }

    private let ok = Result<JSONValue, BridgeRefusal>.success(.object(["ok": .bool(true)]))

    /// The value of an example, as the app builds its own.
    private func example(_ path: String) throws -> JSONValue {
        try XCTUnwrap(JSONValue(JSONSerialization.jsonObject(with: BridgeExamples.json(path))))
    }

    /// `1.0` and `1` are one number for the page.
    private func canonical(_ value: JSONValue) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value.foundation, options: [.sortedKeys]), as: UTF8.self)
    }

    // MARK: The contract's examples

    func testEverySoundExampleIsTakenAndAnsweredAsTheContractSays() throws {
        let names = try BridgeExamples.files().map { $0.deletingPathExtension().lastPathComponent }.filter { $0.hasPrefix("son-") }
        XCTAssertEqual(names.count, 7)
        for name in names where name != "son-etat" {
            let reply = try board.take(BridgeExamples.message(name)).get()
            XCTAssertEqual(reply, try example("reponses/" + name.components(separatedBy: "--")[0]), name)
        }
    }

    func testStateAndItsEventAreTheContractsOwn() throws {
        for (target, value) in [("fond", 0.75), ("musique", 0.5)] {
            XCTAssertEqual(send("volume", ["cible": .string(target), "volume": .number(value)]), ok)
        }
        _ = try board.take(BridgeExamples.message("son-demarrer")).get()
        let state = try board.take(BridgeExamples.message("son-etat")).get()
        XCTAssertEqual(try canonical(state), try canonical(example("reponses/son-etat")))

        output.interrupted = true
        XCTAssertEqual(try events.map { try canonical($0.envelope) }, [try canonical(example("evenements/son-etat"))])
    }

    // MARK: Order by order

    func testStartHandsOverTheFileTheLaneAndTheLoop() throws {
        XCTAssertEqual(start("pluie", lane: "musique", loops: true), ok)
        XCTAssertEqual(start("porte", lane: "bruitage", loops: false), ok)
        XCTAssertEqual(output.voices.map(\.file.lastPathComponent), Array(repeating: String(repeating: "c", count: 64), count: 2))
        XCTAssertEqual(output.voices.map(\.lane), [.music, .effect])
        XCTAssertEqual(output.voices.map(\.loops), [true, false])
        XCTAssertTrue(output.voices.allSatisfy(\.playing))
        XCTAssertEqual(playingIds(), ["pluie", "porte"])
        XCTAssertEqual(events, [], "an order of the page is not an event")
    }

    func testGainIsInDecibelsAndTheFadeInIsLinear() {
        start("moteurs", gain: -20, fade: 2)
        XCTAssertEqual(output.voices[0].level, 0)
        after(0.5)
        XCTAssertEqual(output.voices[0].level, 0.025, accuracy: 1e-9)
        after(0.5)
        XCTAssertEqual(output.voices[0].level, 0.05, accuracy: 1e-9)
        after(10)
        XCTAssertEqual(output.voices[0].level, 0.1, accuracy: 1e-9)
        start("fort", gain: 24)
        XCTAssertEqual(output.voices[1].level, 15.8489, accuracy: 1e-4)
        start("faible", gain: -60)
        XCTAssertEqual(output.voices[2].level, 0.001, accuracy: 1e-9)
    }

    func testStopFadesOutThenLetsTheSoundGo() {
        start("moteurs")
        XCTAssertEqual(send("arreter", ["id": .string("moteurs"), "fondu": .number(1)]), ok)
        XCTAssertEqual(playingIds(), [], "a sound fading out no longer plays for the page")
        after(0.25)
        XCTAssertEqual(output.voices[0].level, 0.75, accuracy: 1e-9)
        XCTAssertTrue(output.voices[0].playing)
        after(0.75)
        XCTAssertFalse(output.voices[0].playing)
        XCTAssertEqual(events, [])
    }

    func testStopDuringTheFadeInStartsFromTheLevelReached() {
        start("moteurs", fade: 4)
        after(1)
        _ = send("arreter", ["id": .string("moteurs"), "fondu": .number(2)])
        after(1)
        XCTAssertEqual(output.voices[0].level, 0.125, accuracy: 1e-9)
    }

    func testStopWithoutAFadeIsAtOnce() {
        start("moteurs")
        _ = send("arreter", ["id": .string("moteurs"), "fondu": .integer(0)])
        XCTAssertFalse(output.voices[0].playing)
    }

    func testAnUnknownIdIsNotAnError() {
        XCTAssertEqual(send("arreter", ["id": .string("absent"), "fondu": .number(1)]), ok)
        XCTAssertEqual(send("gain", ["id": .string("absent"), "gain_db": .number(-3), "fondu": .number(1)]), ok)
    }

    func testGainMovesFromTheLevelReachedAndIsTold() throws {
        start("moteurs", gain: 0)
        XCTAssertEqual(send("gain", ["id": .string("moteurs"), "gain_db": .number(-20), "fondu": .number(1)]), ok)
        after(0.5)
        XCTAssertEqual(output.voices[0].level, 0.55, accuracy: 1e-9)
        after(0.5)
        XCTAssertEqual(output.voices[0].level, 0.1, accuracy: 1e-9)
        guard case .object(let state) = try send("etat").get(), case .array(let sounds)? = state["sons"],
              case .object(let sound)? = sounds.first else { return XCTFail("no sound in the state") }
        XCTAssertEqual(sound["gain_db"], .number(-20))
    }

    func testStartingAPlayingIdRestartsIt() {
        start("moteurs")
        start("moteurs", gain: -6)
        XCTAssertEqual(output.voices.map(\.playing), [false, true])
        XCTAssertEqual(playingIds(), ["moteurs"])
        // Also when it was fading out.
        _ = send("arreter", ["id": .string("moteurs"), "fondu": .number(5)])
        start("moteurs")
        XCTAssertEqual(output.voices.map(\.playing), [false, false, true])
        XCTAssertEqual(events, [])
    }

    /// Which sound replaces which is the page's decision.
    func testASecondMusicStopsNothing() {
        start("un", lane: "musique")
        start("deux", lane: "musique")
        XCTAssertEqual(playingIds(), ["un", "deux"])
    }

    func testCutTakesEverythingOrOnlyTheseLanes() {
        for (id, lane) in [("pluie", "fond"), ("theme", "musique"), ("porte", "bruitage")] { start(id, lane: lane) }
        XCTAssertEqual(send("tout_couper", ["fondu": .number(1), "lectures": .array([.string("musique"), .string("fond")])]), ok)
        XCTAssertEqual(playingIds(), ["porte"])
        after(1)
        XCTAssertEqual(output.voices.map(\.playing), [false, false, true])
        XCTAssertEqual(send("tout_couper", ["fondu": .number(0)]), ok)
        XCTAssertEqual(output.voices.map(\.playing), [false, false, false])
    }

    func testCutAtOnceAlsoTakesWhatWasFadingOut() {
        start("moteurs")
        _ = send("arreter", ["id": .string("moteurs"), "fondu": .number(30)])
        // A longer fade never holds back a sound that is leaving.
        _ = send("tout_couper", ["fondu": .number(60)])
        after(30)
        XCTAssertFalse(output.voices[0].playing)
        start("theme")
        _ = send("arreter", ["id": .string("theme"), "fondu": .number(30)])
        _ = send("tout_couper", ["fondu": .number(0)])
        XCTAssertFalse(output.voices[1].playing)
    }

    func testVolumesReachTheOutputAndSurviveARelaunch() throws {
        _ = board
        XCTAssertEqual(output.volumes, [.general: 1, .background: 1, .music: 1, .effect: 1])
        XCTAssertEqual(send("volume", ["cible": .string("general"), "volume": .number(0.4)]), ok)
        XCTAssertEqual(send("volume", ["cible": .string("bruitage"), "volume": .integer(0)]), ok)
        XCTAssertEqual(output.volumes, [.general: 0.4, .background: 1, .music: 1, .effect: 0])
        output.volumes = [:]
        board = makeBoard()
        XCTAssertEqual(output.volumes, [.general: 0.4, .background: 1, .music: 1, .effect: 0])
    }

    // MARK: Events

    func testASoundHeardToItsEndIsToldOnce() throws {
        start("alarme", lane: "bruitage", loops: false)
        let end = output.voices[0].onEnd
        end?()
        end?()
        XCTAssertEqual(try events.map { try canonical($0.envelope) }, [try canonical(example("evenements/son-fini"))])
        XCTAssertEqual(playingIds(), [])
    }

    func testASoundThatEndsWhileFadingOutIsNotTold() {
        start("alarme", lane: "bruitage", loops: false)
        _ = send("arreter", ["id": .string("alarme"), "fondu": .number(5)])
        output.voices[0].onEnd?()
        XCTAssertEqual(events, [])
        XCTAssertFalse(output.voices[0].playing)
    }

    func testAnInterruptionIsToldWhenItBeginsAndWhenItEnds() {
        start("moteurs")
        output.interrupted = true
        output.interrupted = false
        XCTAssertEqual(events.map(\.type), ["son_etat", "son_etat"])
        XCTAssertEqual(events.map { $0.fields["interrompu"] }, [.bool(true), .bool(false)])
        XCTAssertEqual(playingIds(), ["moteurs"])
    }

    // MARK: Refusals

    func testRefusalsOfTheContract() {
        start("moteurs")
        XCTAssertEqual(start("moteurs", media: "a"), .failure(.missingMedium))
        XCTAssertEqual(start("moteurs", media: "b"), .failure(.unreadableSound))
        output.refuses = true
        XCTAssertEqual(start("moteurs"), .failure(.failed))
        XCTAssertTrue(output.voices[0].playing, "a refused restart must leave what played")
        XCTAssertEqual(playingIds(), ["moteurs"])
        XCTAssertEqual([BridgeRefusal.missingMedium, .unreadableSound, .failed].map(\.rawValue),
                       ["media_absent", "son_illisible", "echec"])
    }

    func testMessagesOutOfTheContractAreRefused() {
        let good: [String: JSONValue] = ["ordre": .string("demarrer"), "id": .string("a"), "nom": .string("A"),
                                         "media": .string(String(repeating: "0", count: 64)), "lecture": .string("fond"),
                                         "boucle": .bool(true), "gain_db": .integer(-9), "fondu": .integer(1)]
        XCTAssertNoThrow(try SoundOrder(BridgeMessage(type: "son", fields: good)))
        let bad: [(String, JSONValue?)] = [
            ("id", nil), ("id", .string("")), ("id", .string(String(repeating: "é", count: 201))), ("id", .integer(1)),
            ("nom", nil), ("media", .string("../../secret")), ("media", .string(String(repeating: "A", count: 64))),
            ("lecture", .string("bruit")), ("boucle", .integer(1)), ("gain_db", .number(24.5)), ("gain_db", .number(-60.5)),
            ("gain_db", .string("-9")), ("fondu", .number(-1)), ("fondu", .integer(61)), ("volume", .integer(1)), ("ordre", nil),
        ]
        for (name, value) in bad {
            var fields = good
            fields[name] = value
            XCTAssertEqual(board.take(BridgeMessage(type: "son", fields: fields)), .failure(.malformed), "\(name) \(String(describing: value))")
        }
        XCTAssertEqual(send("tout_couper", ["fondu": .integer(0), "lectures": .array([])]), .failure(.malformed))
        XCTAssertEqual(send("volume", ["cible": .string("general"), "volume": .number(1.1)]), .failure(.malformed))
        XCTAssertEqual(send("etat", ["id": .string("a")]), .failure(.malformed))
        XCTAssertEqual(send("chanter"), .failure(.unsupported), "an order of a newer page")
        XCTAssertEqual(output.voices.count, 0)
    }
}
