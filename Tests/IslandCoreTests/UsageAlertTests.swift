import XCTest
@testable import IslandCore

final class UsageAlertTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var tracker = UsageAlertTracker()

    private func read(_ used: Double, at minutes: Double, resetIn hours: Double? = 5, announce: Bool = true) -> UsageAlert? {
        let now = start.addingTimeInterval(minutes * 60)
        let window = UsageWindow(id: "five_hour", usedPercent: used, resetsAt: hours.map { start.addingTimeInterval($0 * 3600) })
        return tracker.record(UsageSnapshot(fetchedAt: now, windows: [window], creditRemaining: nil, creditUnit: nil),
                              source: .claude, announce: announce, now: now)
    }

    func testWarnsOnceAtEachThreshold() {
        XCTAssertNil(read(79, at: 0))
        XCTAssertEqual(read(80, at: 60)?.kind, .threshold(80))
        XCTAssertNil(read(85, at: 120))
        XCTAssertEqual(read(96, at: 180)?.kind, .threshold(95))
        XCTAssertNil(read(99, at: 240))
    }

    func testJumpingPastBothThresholdsWarnsOnce() {
        XCTAssertEqual(read(97, at: 0)?.kind, .threshold(95))
        XCTAssertNil(read(98, at: 15))
    }

    func testWarnsAgainAfterTheWindowResets() {
        XCTAssertNotNil(read(82, at: 0))
        XCTAssertNil(read(3, at: 301, resetIn: 10))
        XCTAssertEqual(read(81, at: 560, resetIn: 10)?.kind, .threshold(80))
    }

    func testFastSpendWarnsWithCooldown() {
        XCTAssertNil(read(10, at: 0))
        XCTAssertEqual(read(35, at: 15)?.kind, .fast(points: 25, minutes: 15))
        XCTAssertNil(read(60, at: 30))
    }

    func testSteadySpendIsNotFast() {
        // 100 % over five hours is exactly sustainable.
        for step in 0..<15 { XCTAssertNil(read(Double(step) * 5, at: Double(step) * 15)) }
    }

    func testWeeklyWindowNeedsASmallerJump() {
        XCTAssertNil(read(20, at: 0, resetIn: 100))
        XCTAssertEqual(read(26, at: 15, resetIn: 100)?.kind, .fast(points: 6, minutes: 15))
    }

    func testGapsAndRepeatedReadingsAreNotABurst() {
        XCTAssertNil(read(10, at: 0))
        XCTAssertNil(read(60, at: 120))
        XCTAssertNil(read(70, at: 120))
    }

    func testEstimatesWhenItRunsOutOnlyBeforeTheReset() throws {
        _ = read(40, at: 0); _ = read(50, at: 15)
        let empty = try XCTUnwrap(tracker.emptyAt(.claude, window: "five_hour"))
        XCTAssertEqual(empty.timeIntervalSince(start), 90 * 60, accuracy: 1)
        tracker = UsageAlertTracker()
        _ = read(10, at: 0); _ = read(11, at: 30)
        XCTAssertNil(tracker.emptyAt(.claude, window: "five_hour"))
    }

    func testSilentModePostponesTheWarning() {
        XCTAssertNil(read(82, at: 0, announce: false))
        XCTAssertEqual(read(83, at: 15)?.kind, .threshold(80))
    }

    func testOldReadingsAreIgnoredAndStateSurvivesARelaunch() throws {
        let old = UsageSnapshot(fetchedAt: start, windows: [UsageWindow(id: "x", usedPercent: 99, resetsAt: nil)], creditRemaining: nil, creditUnit: nil)
        XCTAssertNil(tracker.record(old, source: .claude, announce: true, now: start.addingTimeInterval(7200)))
        XCTAssertNotNil(read(82, at: 0))
        tracker = try JSONDecoder().decode(UsageAlertTracker.self, from: JSONEncoder().encode(tracker))
        XCTAssertNil(read(83, at: 15))
    }
}

final class SoundProfileTests: XCTestCase {
    func testEachDeviceKeepsItsOwnSettings() throws {
        var profiles = SoundProfiles()
        profiles.use(id: "boom", name: "BOOM 3", adaptiveByDefault: true)
        profiles.use(id: "mac", name: "Mac", adaptiveByDefault: true)
        profiles.update("boom") { $0.adaptive = false; $0.manual.bass = -4; $0.kind = "bluetoothSpeaker" }
        let copy = try JSONDecoder().decode(SoundProfiles.self, from: JSONEncoder().encode(profiles))
        XCTAssertEqual(copy["boom"]?.manual.bass, -4)
        XCTAssertEqual(copy["mac"]?.adaptive, true)
        // Coming back never overwrites what was saved.
        profiles.use(id: "boom", name: "BOOM 3", adaptiveByDefault: true)
        XCTAssertEqual(profiles["boom"]?.adaptive, false)
        XCTAssertEqual(profiles["boom"]?.kind, "bluetoothSpeaker")
    }

    func testOldestDeviceIsForgottenPastTheLimit() {
        var profiles = SoundProfiles()
        for index in 0..<(SoundProfiles.limit + 1) {
            profiles.use(id: "\(index)", name: "", adaptiveByDefault: true, now: Date(timeIntervalSince1970: Double(index)))
        }
        XCTAssertEqual(profiles.all.count, SoundProfiles.limit)
        XCTAssertNil(profiles["0"])
    }
}
