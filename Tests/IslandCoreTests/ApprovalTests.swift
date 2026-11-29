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

    func testReadsQuestionsFromBothBoxes() throws {
        let box = try XCTUnwrap(AgentQuestion(payload: data(
            #"{"hook_event_name":"PreToolUse","tool_name":"mcp__ccd_turn__wrap_up","tool_input":{"ask":"¿Sigo?","actions":[{"label":"Sí"},{"action":"commit"}]}}"#), source: .claude))
        XCTAssertEqual(box.text, "¿Sigo?")
        XCTAssertEqual(box.options, ["Sí"])
        let ask = try XCTUnwrap(AgentQuestion(payload: data(
            #"{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"¿Cuál?","options":[{"label":"A"},{"label":"B"}]}]}}"#), source: .claude))
        XCTAssertEqual(ask.options, ["A", "B"])
        XCTAssertNil(AgentQuestion(payload: data(#"{"hook_event_name":"PreToolUse","tool_name":"mcp__ccd_turn__wrap_up","tool_input":{"recap":"x"}}"#), source: .claude))
        XCTAssertNil(AgentQuestion(payload: data(#"{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{}}"#), source: .claude))
    }

    func testQuestionKnowsWhenItWasAnswered() throws {
        let ask = try XCTUnwrap(AgentQuestion(payload: data(
            #"{"hook_event_name":"PreToolUse","session_id":"s","transcript_path":"/x.jsonl","tool_use_id":"t1","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"?"}]}}"#), source: .claude))
        XCTAssertEqual(ask.session, "s")
        XCTAssertTrue(ask.isAnswered(by: data(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1"}]}}"#)))
        XCTAssertFalse(ask.isAnswered(by: data(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2"}]}}"#)))
        let box = try XCTUnwrap(AgentQuestion(payload: data(
            #"{"hook_event_name":"PreToolUse","tool_name":"mcp__ccd_turn__wrap_up","tool_use_id":"t1","tool_input":{"ask":"?"}}"#), source: .claude))
        XCTAssertFalse(box.isAnswered(by: data(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1"}]}}"#)))
        XCTAssertTrue(box.isAnswered(by: data(#"{"type":"user","message":{"content":"sí"}}"#)))
        XCTAssertFalse(box.isAnswered(by: data(#"{"type":"assistant","message":{"content":"x"}}"#)))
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
