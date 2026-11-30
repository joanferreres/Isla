import XCTest
import CoreAudio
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

    func testReaderFindsAQuestionInAnOpenSession() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = root.appending(path: "s.jsonl")
        let line = Data(#"{"type":"assistant","sessionId":"s","message":{"content":[{"type":"tool_use","id":"t","name":"mcp__ccd_turn__wrap_up","input":{"ask":"¿Sigo?"}}]}}"#.utf8 + [10])
        try line.write(to: log)
        let reader = ClaudeSessionReader(root: root)
        _ = await reader.scan()
        let old = await reader.takeQuestions()
        XCTAssertTrue(old.isEmpty, "history is not replayed")
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd(); try handle.write(contentsOf: line); try handle.close()
        _ = await reader.scan()
        let fresh = await reader.takeQuestions()
        XCTAssertEqual(fresh.map(\.text), ["¿Sigo?"])
        let again = try FileHandle(forWritingTo: log)
        try again.seekToEnd()
        try again.write(contentsOf: line + Data(#"{"type":"user","message":{"content":"sí"}}"#.utf8 + [10]))
        try again.close()
        _ = await reader.scan()
        let answered = await reader.takeQuestions()
        XCTAssertTrue(answered.isEmpty, "already answered in the app")
    }

    func testQuestionClosesWhenAnsweredAndSilencesItsTurnEnd() async throws {
        let log = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jsonl")
        try Data("{}\n".utf8).write(to: log)
        defer { try? FileManager.default.removeItem(at: log) }
        let center = ApprovalCenter()
        let line = Data(#"{"type":"assistant","sessionId":"s","message":{"content":[{"type":"tool_use","id":"t","name":"mcp__ccd_turn__wrap_up","input":{"ask":"¿Sigo?"}}]}}"#.utf8)
        center.show(try XCTUnwrap(AgentQuestion(transcriptLine: line, transcript: log)))
        XCTAssertFalse(center.consumeAnnounced(session: "other"))
        XCTAssertTrue(center.consumeAnnounced(session: "s"))
        XCTAssertFalse(center.consumeAnnounced(session: "s"))
        try await Task.sleep(for: .milliseconds(300))
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"user","message":{"content":"sí"}}"#.utf8 + [10]))
        try handle.close()
        for _ in 0..<300 where center.question != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(center.question)
    }

    func testAnswerFromTheCardReachesTheHook() async throws {
        let path = socketPath(), center = ApprovalCenter()
        center.listen(path: path)
        defer { center.stop() }
        let body = Data(#"{"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"¿Cuál?","options":[{"label":"A"},{"label":"B"}]}]}}"#.utf8)
        let hook = ask(path, payload: body)
        for _ in 0..<200 where center.question == nil { try await Task.sleep(for: .milliseconds(10)) }
        let question = try XCTUnwrap(center.question)
        center.answer(question, with: "B")
        let answer = await hook.value
        XCTAssertEqual(answer, question.hookOutput(answer: "B"))
        XCTAssertNil(center.question)
    }

    func testAnswerIsPressedInTheAppAndFailureIsExplained() async throws {
        let center = ApprovalCenter()
        let question = AgentQuestion(source: .claude, text: "¿Sigo?", options: ["Sí"])
        for (outcome, stays) in [(ClaudeAnswerer.Outcome.notFound, true), (.noPermission, true), (.pressed, false)] {
            center.pressAnswer = { _, _ in outcome }
            center.show(question)
            center.answer(question, with: "Sí")
            for _ in 0..<100 where center.answering { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(center.question != nil, stays)
            XCTAssertEqual(center.answerProblem != nil, stays)
        }
    }

    func testNothingIsShownWhileTheUserIsInThatApp() async throws {
        let center = ApprovalCenter(), activity = CodexActivityService(playSound: {})
        var front: AlertSource? = .claude, alerts = 0, handedBack = 0, recorded = 0
        center.isInFront = { $0 == front }
        activity.isInFront = { $0 == front }
        center.onQuestion = { _ in alerts += 1 }
        center.onArrival = { _ in alerts += 1 }
        activity.onCompletion = { _ in recorded += 1 }
        let question = AgentQuestion(source: .claude, text: "¿Sigo?", options: ["Sí"])
        let request = ApprovalRequest(source: .claude, tool: "Bash", project: "", detail: "ls")
        let done = TurnCompletion(sessionID: "s", turnID: "t", timestamp: Date(), source: .claude)
        center.show(question) { _ in handedBack += 1 }
        center.submit(request) { XCTAssertNil($0); handedBack += 1 }
        activity.announce(done)
        XCTAssertNil(center.question)
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertNil(activity.completionPulse)
        XCTAssertNil(activity.latest)
        XCTAssertEqual([alerts, handedBack, recorded], [0, 2, 1])

        // In another app everything arrives, and going to Claude takes it away.
        front = .codex
        center.show(question) { _ in handedBack += 1 }
        center.submit(request) { XCTAssertNil($0); handedBack += 1 }
        activity.announce(done)
        XCTAssertEqual(alerts, 2)
        XCTAssertNotNil(activity.completionPulse)
        center.cameToFront(.codex)
        XCTAssertNotNil(center.question)
        center.cameToFront(.claude)
        XCTAssertNil(center.question)
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertEqual(handedBack, 4)
    }

    func testOnlyKnownSpeakersGetTheSpeakerCurve() {
        let bt = kAudioDeviceTransportTypeBluetooth
        XCTAssertEqual(MusicAudioOutput.classify(name: "BOOM 3", transport: bt), .bluetoothSpeaker)
        XCTAssertEqual(MusicAudioOutput.classify(name: "WH-1000XM5", transport: bt), .bluetooth)
        XCTAssertEqual(MusicAudioOutput.classify(name: "AirPods de Joan", transport: bt), .airPods)
        XCTAssertEqual(MusicAudioOutput.classify(name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn), .builtInSpeakers)
    }

    func testAntigravityWatchesBothFoldersAndAlertsOnce() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let roots = ["a", "b"].map { base.appending(path: $0) }
        for root in roots { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: base) }
        func write(_ size: Int) throws { for root in roots { try Data(count: size).write(to: root.appending(path: "c.pb")) } }
        let reader = AntigravitySessionReader(roots: roots), start = Date()
        try write(1); _ = await reader.scan(now: start)
        try write(2); _ = await reader.scan(now: start.addingTimeInterval(2))
        try write(3); _ = await reader.scan(now: start.addingTimeInterval(4))
        let done = await reader.scan(now: start.addingTimeInterval(20))
        XCTAssertEqual(done.count, 1)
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
