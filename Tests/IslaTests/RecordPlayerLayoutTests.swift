import XCTest
@testable import Isla

final class RecordPlayerLayoutTests: XCTestCase {
    private func layout(_ width: CGFloat, _ height: CGFloat) -> RecordPlayerLayout {
        RecordPlayerLayout(size: CGSize(width: width, height: height), selectorDiameter: min(460, max(260, min(height * 0.62, width * 0.36))))
    }

    func testDiscIsCentredInNormalAndFullScreenWindows() {
        for size in [(1800, 1136), (1180, 790), (2560, 1400), (800, 600)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(layout(size.0, size.1).discOffset, 0, "\(size)")
        }
        XCTAssertEqual(layout(1800, 1136).diameter, 660)
    }

    func testMixerAlwaysFitsAndNeverCoversTheDisc() {
        for width in stride(from: CGFloat(560), through: 2560, by: 20) {
            for height in [480, 790, 1400] as [CGFloat] {
                let value = layout(width, height)
                XCTAssertLessThanOrEqual(value.mixerOffset + RecordPlayerLayout.mixerWidth / 2, width / 2 + 0.01)
                XCTAssertGreaterThan(value.mixerOffset - RecordPlayerLayout.mixerWidth / 2, value.discOffset + value.diameter / 2)
                XCTAssertGreaterThanOrEqual(value.discOffset - value.diameter / 2, -width / 2)
            }
        }
    }
}
