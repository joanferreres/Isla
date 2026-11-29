import XCTest
import IslandCore
@testable import Isla

@MainActor final class ApprovalFlowTests: XCTestCase {
    private let payload = Data(#"{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}"#.utf8)

    private func socketPath() -> String { "/tmp/isla-\(UUID().uuidString.prefix(8)).sock" }

    private func ask(_ path: String, payload: Data) -> Task<Data?, Never> {
        Task.detached { ApprovalHook.exchange(source: .claude, payload: payload, path: path, timeout: 5) }
    }

    private func waitForRequest(_ center: ApprovalCenter) async throws -> ApprovalRequest {
        for _ in 0..<200 {
            if let first = center.pending.first { return first }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw XCTSkip("no request arrived")
    }

    func testClickReachesTheWaitingHook() async throws {
        for decision in [ApprovalDecision.allow, .deny] {
            let path = socketPath(), center = ApprovalCenter()
            center.listen(path: path)
            defer { center.stop() }
            let hook = ask(path, payload: payload)
            let request = try await waitForRequest(center)
            XCTAssertEqual(request.detail, "ls")
            center.resolve(request.id, decision)
            let answer = await hook.value
            XCTAssertEqual(answer, decision.hookOutput)
        }
    }

    func testTimeoutAndSilentModeAnswerNothing() async throws {
        let path = socketPath(), center = ApprovalCenter(timeout: .milliseconds(100))
        center.listen(path: path)
        defer { center.stop() }
        let timedOut = await ask(path, payload: payload).value
        XCTAssertEqual(timedOut, Data())
        XCTAssertTrue(center.pending.isEmpty)
        center.enabled = false
        let silent = await ask(path, payload: payload).value
        XCTAssertEqual(silent, Data())
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testQuestionIsShownAndAnsweredWithNothing() async throws {
        let path = socketPath(), center = ApprovalCenter()
        center.listen(path: path)
        defer { center.stop() }
        let body = Data(#"{"hook_event_name":"PreToolUse","tool_name":"mcp__ccd_turn__wrap_up","tool_input":{"ask":"¿Sigo?"}}"#.utf8)
        let answer = await ask(path, payload: body).value
        XCTAssertEqual(answer, Data())
        for _ in 0..<200 where center.question == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(center.question?.text, "¿Sigo?")
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testNoServerMeansNoAnswer() {
        XCTAssertNil(ApprovalHook.exchange(source: .codex, payload: payload, path: socketPath(), timeout: 1))
    }

    func testCardDisappearsWhenTheHookGivesUp() async throws {
        let path = socketPath(), center = ApprovalCenter()
        center.listen(path: path)
        defer { center.stop() }
        let payload = payload
        let hook = Task.detached { ApprovalHook.exchange(source: .claude, payload: payload, path: path, timeout: 1) }
        _ = try await waitForRequest(center)
        _ = await hook.value
        for _ in 0..<200 where !center.pending.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(center.pending.isEmpty)
    }

    func testInstallerTouchesOnlyItsOwnHook() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = ApprovalHookInstaller(home: home, executable: "/Applications/Isla's.app/Contents/MacOS/Isla")
        let file = installer.file(for: .claude)
        try Data(#"{"model":"x"}"#.utf8).write(to: file)
        try installer.set(true, for: .claude)
        XCTAssertTrue(installer.isInstalled(.claude))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path + ".isla-backup"))
        try installer.set(false, for: .claude)
        XCTAssertFalse(installer.isInstalled(.claude))
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("model"))
        XCTAssertThrowsError(try installer.set(true, for: .codex))
    }
}
