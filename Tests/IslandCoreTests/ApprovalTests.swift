import XCTest
@testable import IslandCore

final class ApprovalTests: XCTestCase {
    private func data(_ text: String) -> Data { Data(text.utf8) }
    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testParsesShellRequestWithFullCommandAndProject() throws {
        let command = "rm -rf build && " + String(repeating: "echo x; ", count: 400)
        let payload = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "PermissionRequest", "tool_name": "Bash",
            "cwd": "/Users/me/work/isla", "tool_input": ["command": command],
        ])
        let request = try XCTUnwrap(ApprovalRequest(payload: payload, source: .claude))
        XCTAssertEqual(request.tool, "Bash")
        XCTAssertEqual(request.project, "isla")
        XCTAssertEqual(request.detail, command)
    }

    func testShowsEveryArgumentForOtherTools() throws {
        let request = try XCTUnwrap(ApprovalRequest(payload: data(
            #"{"hook_event_name":"PermissionRequest","tool_name":"Write","tool_input":{"file_path":"/a.txt","content":"secret"}}"#), source: .codex))
        XCTAssertTrue(request.detail.contains("/a.txt"))
        XCTAssertTrue(request.detail.contains("secret"))
    }

    func testIgnoresOtherEventsQuestionsAndGarbage() {
        XCTAssertNil(ApprovalRequest(payload: data(#"{"hook_event_name":"PreToolUse","tool_name":"Bash"}"#), source: .claude))
        XCTAssertNil(ApprovalRequest(payload: data(#"{"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion"}"#), source: .claude))
        XCTAssertNil(ApprovalRequest(payload: data(#"{"hook_event_name":"PermissionRequest","tool_name":"ExitPlanMode"}"#), source: .claude))
        XCTAssertNil(ApprovalRequest(payload: data("not json"), source: .claude))
    }

    func testInvisibleCharactersAreSpelledOut() {
        let request = ApprovalRequest(source: .claude, tool: "Bash", project: "", detail: "ls\r\u{202E}x\ny")
        XCTAssertEqual(request.displayDetail, "ls⟨U+D⟩⟨U+202E⟩x\ny")
    }

    func testWarnsOnlyWhenTheModeStopsPrompts() {
        for mode in ["bypassPermissions", "dontAsk", "auto"] {
            XCTAssertNotNil(ApprovalModeWarning.claude(settings: data(#"{"permissions":{"defaultMode":"\#(mode)"}}"#)), mode)
        }
        for quiet in [#"{"permissions":{"defaultMode":"default"}}"#, #"{"permissions":{"defaultMode":"acceptEdits"}}"#, "{}", "broken"] {
            XCTAssertNil(ApprovalModeWarning.claude(settings: data(quiet)), quiet)
        }
        XCTAssertNotNil(ApprovalModeWarning.codex(config: "model = \"x\"\napproval_policy = \"never\" # all\n[features]"))
        XCTAssertNil(ApprovalModeWarning.codex(config: "approval_policy = \"on-request\""))
        XCTAssertNil(ApprovalModeWarning.codex(config: "[profiles.yolo]\napproval_policy = \"never\""))
    }

    private func row(_ tool: String, _ input: String, type: String = "assistant", extra: String = "") -> Data {
        data(#"{"type":"\#(type)","sessionId":"s"\#(extra),"message":{"content":[{"type":"tool_use","id":"t1","name":"\#(tool)","input":\#(input)}]}}"#)
    }
    private func question(_ line: Data) -> AgentQuestion? { AgentQuestion(transcriptLine: line, transcript: URL(fileURLWithPath: "/x.jsonl")) }

    func testReadsQuestionsFromTheSessionLog() throws {
        let box = try XCTUnwrap(question(row("mcp__ccd_turn__wrap_up", #"{"ask":"¿Sigo?","actions":[{"label":"Sí"},{"action":"commit"}]}"#)))
        XCTAssertEqual(box.text, "¿Sigo?")
        XCTAssertEqual(box.options, ["Sí"])
        XCTAssertEqual(box.session, "s")
        let ask = try XCTUnwrap(question(row("AskUserQuestion", #"{"questions":[{"question":"¿Cuál?","options":[{"label":"A"},{"label":"B"}]}]}"#)))
        XCTAssertEqual(ask.options, ["A", "B"])
    }

    func testIgnoresWhatIsNotAQuestionForTheUserNow() {
        let ask = #"{"ask":"¿Sigo?"}"#
        XCTAssertNil(question(row("mcp__ccd_turn__wrap_up", #"{"recap":"x"}"#)))
        XCTAssertNil(question(row("Bash", #"{"command":"wrap_up"}"#)))
        XCTAssertNil(question(row("mcp__ccd_turn__wrap_up", ask, type: "user")))
        XCTAssertNil(question(row("mcp__ccd_turn__wrap_up", ask, extra: #","isSidechain":true"#)))
        XCTAssertNil(question(row("mcp__ccd_turn__wrap_up", ask, extra: #","timestamp":"2020-01-01T00:00:00.000Z""#)))
        XCTAssertNil(question(data("wrap_up broken")))
    }

    func testQuestionKnowsWhenItWasAnswered() throws {
        let ask = try XCTUnwrap(question(row("AskUserQuestion", #"{"questions":[{"question":"?"}]}"#)))
        XCTAssertTrue(ask.isAnswered(by: data(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1"}]}}"#)))
        XCTAssertFalse(ask.isAnswered(by: data(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2"}]}}"#)))
        let box = try XCTUnwrap(question(row("mcp__ccd_turn__wrap_up", #"{"ask":"?"}"#)))
        XCTAssertFalse(box.isAnswered(by: data(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1"}]}}"#)))
        XCTAssertTrue(box.isAnswered(by: data(#"{"type":"user","message":{"content":"sí"}}"#)))
        XCTAssertTrue(box.isAnswered(by: data(#"{"type":"queue-operation","operation":"enqueue","content":"sí"}"#)))
        XCTAssertFalse(box.isAnswered(by: data(#"{"type":"queue-operation","operation":"enqueue","content":"<task-notification>x"}"#)))
        XCTAssertFalse(ask.isAnswered(by: data(#"{"type":"queue-operation","operation":"enqueue","content":"sí"}"#)))
        XCTAssertFalse(box.isAnswered(by: data(#"{"type":"assistant","message":{"content":"x"}}"#)))
    }

    func testAnswersAnAskUserQuestionThroughThePermissionHook() throws {
        let payload = data(#"{"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","session_id":"s","tool_input":{"questions":[{"question":"¿Cuál?","header":"h","options":[{"label":"A"},{"label":"B"}]}]}}"#)
        let question = try XCTUnwrap(AgentQuestion(permissionPayload: payload))
        let output = try object(XCTUnwrap(question.hookOutput(answer: "B")))
        let decision = try XCTUnwrap((output["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any])
        XCTAssertEqual(decision["behavior"] as? String, "allow")
        let input = try XCTUnwrap(decision["updatedInput"] as? [String: Any])
        XCTAssertEqual((input["answers"] as? [String: String])?["¿Cuál?"], "B")
        XCTAssertEqual((input["questions"] as? [Any])?.count, 1)
        XCTAssertNil(question.hookOutput(answer: "otra"))
    }

    func testFormsThatNeedTheAppAreNotAnsweredHere() {
        XCTAssertNil(AgentQuestion(permissionPayload: data(#"{"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"1","options":[{"label":"A"}]},{"question":"2","options":[{"label":"B"}]}]}}"#)))
        XCTAssertNil(AgentQuestion(permissionPayload: data(#"{"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"1","multiSelect":true,"options":[{"label":"A"}]}]}}"#)))
        XCTAssertNil(AgentQuestion(permissionPayload: data(#"{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{}}"#)))
    }

    func testQuestionAndPermissionHooksAreIndependent() throws {
        let rtk = data(#"{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"rtk"}]}]}}"#)
        var file = try ApprovalHookConfig.permission.installing(into: rtk, command: "isla --permission-hook claude")
        file = try ApprovalHookConfig.question.installing(into: file, command: "isla --question-hook claude")
        XCTAssertTrue(ApprovalHookConfig.question.isInstalled(in: file))
        file = try ApprovalHookConfig.question.removing(from: file)
        XCTAssertFalse(ApprovalHookConfig.question.isInstalled(in: file))
        XCTAssertTrue(ApprovalHookConfig.permission.isInstalled(in: file))
        let hooks = try XCTUnwrap(try object(file)["hooks"] as? [String: Any])
        XCTAssertEqual((hooks["PreToolUse"] as? [Any])?.count, 1)
    }

    func testDecisionOutput() throws {
        let allow = try object(ApprovalDecision.allow.hookOutput)
        let inner = try XCTUnwrap(allow["hookSpecificOutput"] as? [String: Any])
        XCTAssertEqual(inner["hookEventName"] as? String, "PermissionRequest")
        XCTAssertEqual((inner["decision"] as? [String: Any])?["behavior"] as? String, "allow")
        let deny = try object(ApprovalDecision.deny.hookOutput)
        let decision = (deny["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        XCTAssertEqual(decision?["behavior"] as? String, "deny")
    }

    func testInstallKeepsOtherSettingsAndIsIdempotent() throws {
        let original = data(#"{"model":"x","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"rtk"}]}],"PermissionRequest":[{"hooks":[{"type":"command","command":"mine"}]}]}}"#)
        let once = try ApprovalHookConfig.permission.installing(into: original, command: "isla --permission-hook claude")
        let twice = try ApprovalHookConfig.permission.installing(into: once, command: "isla --permission-hook claude")
        let root = try object(twice)
        XCTAssertEqual(root["model"] as? String, "x")
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        XCTAssertEqual((hooks["PreToolUse"] as? [Any])?.count, 1)
        XCTAssertEqual((hooks["PermissionRequest"] as? [Any])?.count, 2)
        XCTAssertTrue(ApprovalHookConfig.permission.isInstalled(in: twice))

        let removed = try ApprovalHookConfig.permission.removing(from: twice)
        XCTAssertFalse(ApprovalHookConfig.permission.isInstalled(in: removed))
        let after = try XCTUnwrap(try object(removed)["hooks"] as? [String: Any])
        XCTAssertEqual((after["PermissionRequest"] as? [Any])?.count, 1)
        XCTAssertEqual((after["PreToolUse"] as? [Any])?.count, 1)
    }

    func testInstallIntoMissingFileAndRemoveLeavesNothingBehind() throws {
        let created = try ApprovalHookConfig.permission.installing(into: nil, command: "isla --permission-hook codex")
        XCTAssertTrue(ApprovalHookConfig.permission.isInstalled(in: created))
        XCTAssertNil(try object(ApprovalHookConfig.permission.removing(from: created))["hooks"])
    }

    func testNeverRewritesAFileItCannotUnderstand() {
        for bad in ["{ // comment\n}", "[1]", #"{"hooks":"x"}"#, #"{"hooks":{"PermissionRequest":{}}}"#] {
            XCTAssertThrowsError(try ApprovalHookConfig.permission.installing(into: data(bad), command: "c"), bad)
        }
    }
}
