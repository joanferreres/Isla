import AppKit
import XCTest
@testable import Isla

@MainActor final class ChangerTrayTests: XCTestCase {
    private typealias Surface = ChangerTurnSurface.Surface
    private let bounds = CGRect(x: 0, y: 0, width: 440, height: 440)

    func testTrayIsTheVisibleHalfCircle() {
        XCTAssertTrue(Surface.contains(CGPoint(x: 400, y: 220), bounds: bounds, reach: 215))
        XCTAssertFalse(Surface.contains(CGPoint(x: 470, y: 220), bounds: bounds, reach: 215))
        XCTAssertFalse(Surface.contains(CGPoint(x: 400, y: 420), bounds: bounds, reach: 215))
        XCTAssertFalse(Surface.contains(CGPoint(x: 400, y: 220), bounds: bounds, reach: 95))
    }

    func testOpenTrayNoticesThePointerIsOutside() async throws {
        // A window far from any pointer, as after a drag that never reported its end.
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 440, height: 440), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let surface = Surface(frame: bounds)
        surface.reach = 215
        var left = 0
        surface.onPointerLeft = { left += 1 }
        window.contentView?.addSubview(surface)
        surface.watchPointer(true)
        for _ in 0..<150 where left == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThan(left, 0)
        surface.watchPointer(false)
        let before = left
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(left, before)
    }

    func testOnlyKeychainProblemsAskToReconnect() {
        XCTAssertTrue(AIUsageService.isKeychainProblem("Permite a Isla usar «Cursor Safe Storage» del llavero"))
        XCTAssertFalse(AIUsageService.isKeychainProblem("No se pudo consultar Cursor (500)."))
    }
}
