import XCTest
@testable import IslandCore

final class SpectrumBandsTests: XCTestCase {
    private func tone(_ hertz: Double, amplitude: Float = 0.5) -> [Float] {
        (0..<SpectrumBands.frames).map { amplitude * Float(sin(2 * .pi * hertz * Double($0) / 48_000)) }
    }

    func testToneLightsItsOwnBand() {
        let bands = SpectrumBands(count: 48)
        let low = bands.levels(tone(100), sampleRate: 48_000), high = bands.levels(tone(6000), sampleRate: 48_000)
        XCTAssertLessThan(low.firstIndex(of: low.max()!)!, 12)
        XCTAssertGreaterThan(high.firstIndex(of: high.max()!)!, 36)
        XCTAssertTrue((low + high).allSatisfy { (0...1).contains($0) })
    }

    func testSilenceAndShortInputAreFlat() {
        let bands = SpectrumBands(count: 48)
        XCTAssertEqual(bands.levels([Float](repeating: 0, count: SpectrumBands.frames), sampleRate: 48_000).max(), 0)
        XCTAssertEqual(bands.levels([1], sampleRate: 48_000), [Float](repeating: 0, count: 48))
    }
}
