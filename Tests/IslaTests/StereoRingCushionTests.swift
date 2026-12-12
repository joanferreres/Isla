import XCTest
@testable import Isla

final class StereoRingCushionTests: XCTestCase {
    func testUnderrunGrowsTheCushionUpToTheLimit() {
        let ring = StereoRing(frames: 1 << 16)
        let rate = 48_000.0
        var samples = [Float](repeating: 0.1, count: 2 * 48_000)
        var left = [Float](repeating: 0, count: 8192), right = [Float](repeating: 0, count: 8192)
        XCTAssertEqual(ring.currentCushion, StereoRing.minCushion, accuracy: 0.001)
        for _ in 0..<10 {
            samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, frames: 7000) }
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
                ring.pull(frames: 8192, left: l.baseAddress!, right: r.baseAddress!, sampleRate: rate)
                ring.pull(frames: 8192, left: l.baseAddress!, right: r.baseAddress!, sampleRate: rate)
            } }
        }
        XCTAssertGreaterThan(ring.currentCushion, StereoRing.minCushion)
        XCTAssertLessThanOrEqual(ring.currentCushion, StereoRing.maxCushion)
        ring.reset()
        XCTAssertEqual(ring.currentCushion, StereoRing.minCushion, accuracy: 0.001)
    }
}

final class EQRateTests: XCTestCase {
    func testDeviceClockWinsOverTheTapsReportedRate() {
        // Bluetooth: the tap says 48 kHz but the aggregate runs at 44.1 kHz.
        XCTAssertEqual(AdaptiveEQEngine.effectiveRate(device: 44_100, tap: 48_000), 44_100)
        XCTAssertEqual(AdaptiveEQEngine.effectiveRate(device: nil, tap: 48_000), 48_000)
        XCTAssertEqual(AdaptiveEQEngine.effectiveRate(device: 0, tap: 48_000), 48_000)
    }
}
