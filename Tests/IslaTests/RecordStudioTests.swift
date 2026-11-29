import XCTest
import IslandCore
@testable import Isla

@MainActor final class RecordStudioTests: XCTestCase {
    func testRingReturnsOnlyWhatWasPlayed() {
        let ring = StereoRing(frames: 4096)
        XCTAssertNil(ring.recent(8))
        ring.write([Float](repeating: 0.5, count: 4000), frames: 2000)
        var left = [Float](repeating: 0, count: 1000), right = left
        ring.pull(frames: 1000, left: &left, right: &right, sampleRate: 8000)
        XCTAssertEqual(ring.recent(1000), [Float](repeating: 0.5, count: 1000))
        XCTAssertNil(ring.recent(1500))
    }

    func testSleepTimerReallyPausesEvenIfThePlayerIgnoresTheFirstOrder() async throws {
        let reader = StubbornReader(ignoring: 2)
        let music = AppleMusicService(reader: reader)
        let timer = SleepTimer(tick: .milliseconds(20))
        // No snapshot, and playback "disconnected" as when the screen sleeps: it must still stop the music.
        timer.start(.minutes(0), music: music)
        for _ in 0..<400 where timer.plan != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(timer.plan)
        XCTAssertNil(timer.problem)
        let playing = await reader.playing
        XCTAssertFalse(playing)
    }

    func testSleepTimerFadesAndRestoresTheVolume() async throws {
        let reader = StubbornReader(ignoring: 0)
        let music = AppleMusicService(reader: reader)
        music.state.update(MediaSnapshot(trackID: "a", title: "", artist: "", playing: true, position: 8, duration: 10))
        music.receivedAt = Date()
        let timer = SleepTimer(tick: .milliseconds(100))
        timer.start(.songs(1), music: music)
        for _ in 0..<600 where timer.plan != nil { try await Task.sleep(for: .milliseconds(10)) }
        let playing = await reader.playing, volumes = await reader.volumes
        XCTAssertFalse(playing)
        XCTAssertLessThan(volumes.min() ?? 80, 30)
        XCTAssertEqual(volumes.last, 80)
    }

    func testCancellingTheTimerLeavesTheMusicPlaying() async throws {
        let reader = StubbornReader(ignoring: 0)
        let timer = SleepTimer(tick: .milliseconds(20))
        timer.start(.minutes(5), music: AppleMusicService(reader: reader))
        timer.cancel()
        try await Task.sleep(for: .milliseconds(100))
        let playing = await reader.playing
        XCTAssertTrue(playing)
    }

    func testSameShortcutTwiceSwapsTheStyle() {
        let presentation = RecordPlayerPresentation()
        let before = (presentation.palette, presentation.style)
        defer { presentation.select(before.0); presentation.select(before.1) }
        presentation.select(RecordPlayerStyle.classic); presentation.select(RecordPlayerPalette.noir)
        presentation.choose(.blue, style: nil)
        XCTAssertEqual(presentation.style, .classic)
        presentation.choose(.blue, style: nil)
        XCTAssertEqual(presentation.style, .studio)
        presentation.choose(.ruby, style: nil)
        XCTAssertEqual(presentation.style, .studio)
        presentation.choose(.ruby, style: nil)
        XCTAssertEqual(presentation.style, .classic)
        presentation.choose(.ruby, style: .studio)
        presentation.choose(.ruby, style: .studio)
        XCTAssertEqual(presentation.style, .studio)
    }

    func testOwnPresetsSkipTheFactoryOnes() {
        let text = "Manual|0|0|0|0|0|0|0|0|0|0\nRock|500|400|300|150|-50|-100|50|250|350|450\nMío|100|0|0|0|0|0|0|0|0|-1500\nroto|1\n"
        let own = MusicPresets.parse(text)
        XCTAssertEqual(Array(own.keys), ["Mío"])
        XCTAssertEqual(own["Mío"]?.last, -12)
    }

    func testStudioSurfacesKeepTextReadable() {
        for palette in RecordPlayerPalette.allCases {
            XCTAssertGreaterThan(contrast(NSColor(palette.ink), NSColor(palette.raised)), 4.5, palette.title)
            XCTAssertGreaterThan(contrast(palette.background, NSColor(palette.accent)), 4.5, palette.title)
        }
    }

    func testAppleMusicShuffleIsReachableThroughTheProtocol() async {
        // It was nested inside volume(), so the protocol's "not available" default answered instead.
        let reader: any AppleMusicReading = AppleMusicBridge()
        do { _ = try await reader.shuffle(nil) }
        catch { XCTAssertNotEqual(error.localizedDescription, "El modo aleatorio no está disponible.") }
    }

    private func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        func luminance(_ color: NSColor) -> Double {
            let c = color.usingColorSpace(.sRGB)!
            func part(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(c.redComponent) + 0.7152 * part(c.greenComponent) + 0.0722 * part(c.blueComponent)
        }
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

private actor StubbornReader: AppleMusicReading {
    private(set) var playing = true
    private(set) var volumes: [Int] = []
    private var volumeLevel = 80
    private var ignoring: Int
    init(ignoring: Int) { self.ignoring = ignoring }
    func isRunning() async -> Bool { true }
    func read() async throws -> MediaSnapshot? { MediaSnapshot(trackID: "a", title: "", artist: "", playing: playing, position: 0, duration: 10) }
    func cachedArtwork(trackID: String) async -> Data? { nil }
    func rememberCachedArtwork(_ data: Data, for trackID: String) async {}
    func adoptSystemArtwork(for trackID: String) async {}
    func artwork(trackID: String) async throws -> Data? { nil }
    func neighbors() async throws -> MusicNeighbors? { nil }
    func send(_ command: MediaCommand) async throws {
        if ignoring > 0 { ignoring -= 1 } else { playing = false }
    }
    func volume(_ value: Int?) async throws -> Int {
        if let value { volumeLevel = value; volumes.append(value) }
        return volumeLevel
    }
}
