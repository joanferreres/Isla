import XCTest
@testable import IslandCore

final class MusicResumeTargetTests: XCTestCase {
    func testAutomaticWakesLastPlayedApp() {
        XCTAssertEqual(MediaSource.resumeTarget(preference: .automatic, lastPlayed: .spotify), .spotify)
        XCTAssertEqual(MediaSource.resumeTarget(preference: .automatic, lastPlayed: .appleMusic), .appleMusic)
    }
    func testAutomaticWithoutHistoryFallsBackToAppleMusic() {
        XCTAssertEqual(MediaSource.resumeTarget(preference: .automatic, lastPlayed: nil), .appleMusic)
    }
    func testExplicitChoiceInSettingsWins() {
        XCTAssertEqual(MediaSource.resumeTarget(preference: .spotify, lastPlayed: .appleMusic), .spotify)
        XCTAssertEqual(MediaSource.resumeTarget(preference: .appleMusic, lastPlayed: .spotify), .appleMusic)
    }
    func testBundleIDs() {
        XCTAssertEqual(MediaSource.spotify.bundleID, "com.spotify.client")
        XCTAssertEqual(MediaSource.appleMusic.bundleID, "com.apple.Music")
    }
}
