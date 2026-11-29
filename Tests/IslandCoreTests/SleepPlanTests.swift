import XCTest
@testable import IslandCore

final class SleepPlanTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testMinutesCountDownWhateverIsPlaying() {
        var plan = SleepPlan(.minutes(15), startedAt: start, track: "a")
        XCTAssertEqual(plan.secondsLeft(now: start.addingTimeInterval(60), track: nil, position: 0, duration: 0), 840)
        XCTAssertEqual(plan.secondsLeft(now: start.addingTimeInterval(5000), track: "z", position: 0, duration: 0), 0)
    }

    func testSongsCountChangesOfTrack() {
        var plan = SleepPlan(.songs(2), startedAt: start, track: "a")
        XCTAssertNil(plan.secondsLeft(now: start, track: "a", position: 10, duration: 200))
        XCTAssertEqual(plan.secondsLeft(now: start, track: "b", position: 190, duration: 200) ?? -1, 9.4, accuracy: 0.01)
        XCTAssertEqual(plan.songsLeft, 1)
        XCTAssertEqual(plan.secondsLeft(now: start, track: "c", position: 0, duration: 200), 0)
    }

    func testLosingThePlayerForAMomentDoesNotEndIt() {
        var plan = SleepPlan(.songs(1), startedAt: start, track: "a")
        XCTAssertNil(plan.secondsLeft(now: start, track: nil, position: 0, duration: 0))
        XCTAssertNotNil(plan.secondsLeft(now: start, track: "a", position: 0, duration: 200))
    }

    func testPresetsAreCompleteAndSummarised() {
        XCTAssertEqual(EqualizerPresets.names.count, 22)
        for name in EqualizerPresets.names {
            let bands = EqualizerPresets.bands(name)!
            XCTAssertEqual(bands.count, EqualizerPresets.frequencies.count, name)
            XCTAssertTrue(bands.allSatisfy { (-12...12).contains($0) }, name)
        }
        XCTAssertEqual(EqualizerPresets.summary(EqualizerPresets.bands("Rock")!), .init(bass: 3, mid: 0, treble: 4))
    }
}
