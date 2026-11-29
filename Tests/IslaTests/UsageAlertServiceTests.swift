import XCTest
import IslandCore
@testable import Isla

@MainActor final class UsageAlertServiceTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "isla-test-\(UUID().uuidString)")! }
    private func snapshot(_ used: Double) -> UsageSnapshot {
        UsageSnapshot(fetchedAt: Date(), windows: [UsageWindow(id: "five_hour", usedPercent: used, resetsAt: Date().addingTimeInterval(3600))],
                      creditRemaining: nil, creditUnit: nil)
    }

    func testAnnouncesOnceEvenAfterRelaunch() {
        let store = defaults()
        var alerts: [UsageAlert] = []
        for used in [83.0, 84.0] {
            let service = UsageAlertService(defaults: store)
            service.announces = { true }
            service.onAlert = { alerts.append($0) }
            service.record(snapshot(used), source: .claude)
        }
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(UsageAlertText.title(alerts[0]), "Claude: 83 % gastado")
        XCTAssertTrue(UsageAlertText.detail(alerts[0]).contains("Sesión · 5 horas"))
    }

    func testSwitchedOffStaysQuiet() {
        let service = UsageAlertService(defaults: defaults())
        service.onAlert = { _ in XCTFail("should not warn") }
        service.record(snapshot(99), source: .cursor)
    }

    func testPermissionOutranksAWarningAndSilentModeClearsIt() {
        let center = ApprovalCenter()
        center.show(UsageAlert.example(.claude))
        XCTAssertNotNil(center.usageAlert)
        center.enabled = false
        XCTAssertNil(center.usageAlert)
        center.show(UsageAlert.example(.claude))
        XCTAssertNil(center.usageAlert)
    }

    func testDeviceProfileCorrectsTheGuessAndPersists() throws {
        let saved = defaults()
        let store = SoundProfileStore(defaults: saved)
        let output = MusicAudioOutput(kind: .bluetooth, name: "Cascos", uid: "u1")
        XCTAssertNotNil(store.use(output, adaptiveByDefault: true))
        store.update("u1") { $0.kind = MusicAudioOutputKind.bluetoothSpeaker.rawValue }
        XCTAssertEqual(SoundProfileStore(defaults: saved).corrected(output).kind, .bluetoothSpeaker)
        XCTAssertNil(store.use(MusicAudioOutput(kind: .other, name: "", uid: ""), adaptiveByDefault: true))
    }
}
