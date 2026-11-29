import XCTest
@testable import Isla

@MainActor final class LidPermissionTests: XCTestCase {
    func testAutomaticStartNeverTouchesScreenCaptureWithoutPermission() async {
        let lid = LidEffectController(preferences: PreferencesStore(), angleRead: { 100 }, hasPermission: { false })
        // Launch, wake and activation all come through here.
        for _ in 0..<3 { await lid.enable() }
        XCTAssertFalse(lid.enabled)
        XCTAssertNotNil(lid.error)
        XCTAssertNil(lid.visual.accessError, "the capture API was reached")
        lid.disable()
    }
}
