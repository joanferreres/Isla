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

    func testOwnPresetsSkipTheFactoryOnes() {
        let text = "Manual|0|0|0|0|0|0|0|0|0|0\nRock|500|400|300|150|-50|-100|50|250|350|450\nMío|100|0|0|0|0|0|0|0|0|-1500\nroto|1\n"
        let own = MusicPresets.parse(text)
        XCTAssertEqual(Array(own.keys), ["Mío"])
        XCTAssertEqual(own["Mío"]?.last, -12)
    }

    func testRingMovesWithoutTheEqualizer() {
        let first = RecordSpectrumRing.idleLevels(at: 10), later = RecordSpectrumRing.idleLevels(at: 10.2)
        XCTAssertEqual(first.count, RecordSpectrumRing.bars / 2)
        XCTAssertNotEqual(first, later)
        for time in [0, 10, 3599.7, .nan] { XCTAssertTrue(RecordSpectrumRing.idleLevels(at: time).allSatisfy { (0.03...1).contains($0) }) }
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
