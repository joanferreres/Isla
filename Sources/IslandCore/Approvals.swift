import Foundation

/// A permission prompt that Claude Code or Codex is about to show, received through their
/// `PermissionRequest` hook.
public struct ApprovalRequest: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let source: AlertSource
    public let tool: String
    public let project: String
    /// Everything the tool is about to do. Never shortened: the user approves what they can read.
    public let detail: String

    public init(source: AlertSource, tool: String, project: String, detail: String) {
        id = UUID()
        self.source = source; self.tool = tool; self.project = project; self.detail = detail
    }

    /// `detail` with control and invisible characters spelled out, so nothing can hide or reorder text.
    public var displayDetail: String {
        detail.unicodeScalars.map { scalar in
            if scalar == "\n" || scalar == "\t" { return String(scalar) }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return "⟨U+\(String(scalar.value, radix: 16, uppercase: true))⟩"
            default: return String(scalar)
            }
        }.joined()
    }

    /// Questions and plan reviews need an answer, not a yes/no, so they stay in their own app.
    private static let interactiveTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    public init?(payload: Data, source: AlertSource) {
        guard let root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              root["hook_event_name"] as? String == "PermissionRequest",
              let tool = root["tool_name"] as? String,
              !Self.interactiveTools.contains(tool) else { return nil }
        let input = root["tool_input"] as? [String: Any] ?? [:]
        // Every argument is listed: a command can carry more than its text (sandbox, working folder…).
        let others = input.keys.filter { $0 != "command" && $0 != "description" }.sorted().map { key in
            let value = input[key]!
            if let text = value as? String { return "\(key): \(text)" }
            let json = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
            return "\(key): \(json.map { String(decoding: $0, as: UTF8.self) } ?? "?")"
        }
        let command = input["command"] as? String
        let detail = ((command.map { [$0] } ?? []) + others).joined(separator: "\n")
        let directory = root["cwd"] as? String ?? ""
        self.init(source: source, tool: tool,
                  project: directory.isEmpty ? "" : URL(fileURLWithPath: directory).lastPathComponent,
                  detail: detail)
    }
}

/// A question Claude is about to put on screen. Isla only repeats it; it is answered in the app.
public struct AgentQuestion: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public let source: AlertSource
    public let text: String
    public let options: [String]
    public private(set) var session = ""
    public private(set) var transcript: URL?
    /// Set when the answer is a tool result; nil when it is the user's next message.
    public private(set) var toolUseID: String?
    private var rawInput: Data?
    /// From `AskUserQuestion` rather than the next-step box.
    public private(set) var isTool = false

    public init(source: AlertSource, text: String, options: [String]) {
        self.source = source; self.text = text; self.options = options
    }

    /// Whether a new transcript line shows that the question is no longer waiting.
    public func isAnswered(by line: Data) -> Bool {
        guard let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return false }
        // Answered while the turn was still being written: the message waits in the queue.
        if row["type"] as? String == "queue-operation", row["operation"] as? String == "enqueue" {
            let text = row["content"] as? String ?? ""
            return !isTool && !text.isEmpty && !text.hasPrefix("<")
        }
        guard row["type"] as? String == "user", row["isSidechain"] as? Bool != true, row["isMeta"] as? Bool != true,
              let content = (row["message"] as? [String: Any])?["content"] else { return false }
        let blocks = content as? [[String: Any]] ?? []
        let results = blocks.filter { $0["type"] as? String == "tool_result" }
        if let toolUseID { return results.contains { $0["tool_use_id"] as? String == toolUseID } }
        return results.isEmpty
    }

    /// The same `AskUserQuestion`, arriving through the permission hook, which can carry the answer back.
    /// Only one single-choice question: anything else needs the app's own form.
    public init?(permissionPayload payload: Data) {
        guard let root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              root["hook_event_name"] as? String == "PermissionRequest", root["tool_name"] as? String == "AskUserQuestion",
              let input = root["tool_input"] as? [String: Any], let questions = input["questions"] as? [[String: Any]],
              questions.count == 1, questions[0]["multiSelect"] as? Bool != true,
              let text = questions[0]["question"] as? String,
              let options = questions[0]["options"] as? [[String: Any]] else { return nil }
        self.init(source: .claude, text: text, options: options.compactMap { $0["label"] as? String })
        guard !self.options.isEmpty else { return nil }
        session = root["session_id"] as? String ?? ""
        if let path = root["transcript_path"] as? String, path.hasSuffix(".jsonl") { transcript = URL(fileURLWithPath: path) }
        isTool = true
        rawInput = try? JSONSerialization.data(withJSONObject: input)
    }

    /// What the permission hook prints to answer with one of the options.
    public func hookOutput(answer: String) -> Data? {
        guard options.contains(answer), let rawInput,
              var input = (try? JSONSerialization.jsonObject(with: rawInput)) as? [String: Any] else { return nil }
        input["answers"] = [text: answer]
        let decision: [String: Any] = ["behavior": "allow", "updatedInput": input]
        return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]])
    }

    /// A question written in Claude Code's session log: an `AskUserQuestion`, or the desktop app's
    /// "next step" box (`wrap_up`; turns that ask nothing have no `ask`).
    public init?(transcriptLine line: Data, transcript: URL, now: Date = Date()) {
        // Cheap filter first: most lines are huge tool results.
        guard line.range(of: Data("wrap_up".utf8)) != nil || line.range(of: Data("AskUserQuestion".utf8)) != nil,
              let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              row["type"] as? String == "assistant", row["isSidechain"] as? Bool != true,
              let content = (row["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return nil }
        if let stamp = row["timestamp"] as? String {
            let format = ISO8601DateFormatter()
            format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = format.date(from: stamp), now.timeIntervalSince(date) > 60 { return nil }
        }
        for block in content where block["type"] as? String == "tool_use" {
            guard let tool = block["name"] as? String, let input = block["input"] as? [String: Any] else { continue }
            if tool == "AskUserQuestion" {
                let questions = input["questions"] as? [[String: Any]] ?? []
                let texts = questions.compactMap { $0["question"] as? String }
                guard !texts.isEmpty else { continue }
                let options = (questions.first?["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
                self.init(source: .claude, text: texts.joined(separator: "\n"), options: options)
                toolUseID = block["id"] as? String
                isTool = true
            } else if tool == "mcp__ccd_turn__wrap_up", let ask = input["ask"] as? String, !ask.isEmpty {
                let options = (input["actions"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
                self.init(source: .claude, text: ask, options: options)
            } else { continue }
            session = row["sessionId"] as? String ?? ""
            self.transcript = transcript
            return
        }
        return nil
    }
}

public enum ApprovalDecision: Sendable, Equatable {
    case allow, deny

    /// What the hook prints. Printing nothing leaves the app's own prompt in charge.
    public var hookOutput: Data {
        let decision = self == .allow
            ? #"{"behavior":"allow"}"#
            : #"{"behavior":"deny","message":"Denegado desde Isla."}"#
        return Data(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":\#(decision)}}"#.utf8)
    }
}

/// Adds or removes one of Isla's hooks in `~/.claude/settings.json` or `~/.codex/hooks.json`,
/// leaving every other setting and hook as it was.
public struct ApprovalHookConfig: Sendable {
    public let event: String
    public let marker: String
    private let matcher: String?
    private let timeout: Int

    /// Answers permission prompts.
    public static let permission = Self(event: "PermissionRequest", marker: "--permission-hook", matcher: nil, timeout: 100)
    /// Used by 0.8.86–0.8.87 to watch questions; kept only to remove it.
    public static let question = Self(event: "PreToolUse", marker: "--question-hook",
                                      matcher: "AskUserQuestion|mcp__ccd_turn__wrap_up", timeout: 10)

    public struct Unreadable: LocalizedError {
        public var errorDescription: String? { "El archivo de ajustes tiene un formato que Isla no reconoce; no se ha tocado." }
    }

    public func isInstalled(in data: Data) -> Bool {
        guard let groups = try? parse(data).groups else { return false }
        return groups.contains { handlers($0).contains(where: isOurs) }
    }

    public func installing(into data: Data?, command: String) throws -> Data {
        var (root, hooks, groups) = try parse(data)
        groups = withoutOurs(groups)
        var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": timeout] as [String: Any]]]
        group["matcher"] = matcher
        groups.append(group)
        hooks[event] = groups
        root["hooks"] = hooks
        return try serialize(root)
    }

    public func removing(from data: Data) throws -> Data {
        var (root, hooks, groups) = try parse(data)
        groups = withoutOurs(groups)
        hooks[event] = groups.isEmpty ? nil : groups
        root["hooks"] = hooks.isEmpty ? nil : hooks
        return try serialize(root)
    }

    private func parse(_ data: Data?) throws -> (root: [String: Any], hooks: [String: Any], groups: [[String: Any]]) {
        var root: [String: Any] = [:]
        if let data, !data.allSatisfy({ [9, 10, 13, 32].contains($0) }) {
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Unreadable() }
            root = object
        }
        var hooks: [String: Any] = [:]
        if let value = root["hooks"] {
            guard let object = value as? [String: Any] else { throw Unreadable() }
            hooks = object
        }
        var groups: [[String: Any]] = []
        if let value = hooks[event] {
            guard let list = value as? [[String: Any]] else { throw Unreadable() }
            groups = list
        }
        return (root, hooks, groups)
    }

    private func handlers(_ group: [String: Any]) -> [[String: Any]] { group["hooks"] as? [[String: Any]] ?? [] }
    private func isOurs(_ handler: [String: Any]) -> Bool {
        (handler["command"] as? String)?.contains(marker) == true
    }

    private func withoutOurs(_ groups: [[String: Any]]) -> [[String: Any]] {
        groups.compactMap { group in
            let all = handlers(group)
            guard all.contains(where: isOurs) else { return group }
            let others = all.filter { !isOurs($0) }
            guard !others.isEmpty else { return nil }
            var kept = group
            kept["hooks"] = others
            return kept
        }
    }

    private func serialize(_ root: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

/// Why a card would never appear: the app is set to not ask. Only the user-wide default is read;
/// a session can still pick another mode.
public enum ApprovalModeWarning {
    public static func claude(settings: Data) -> String? {
        let root = (try? JSONSerialization.jsonObject(with: settings)) as? [String: Any]
        guard let mode = (root?["permissions"] as? [String: Any])?["defaultMode"] as? String else { return nil }
        let effect: String
        switch mode {
        case "bypassPermissions", "dontAsk": effect = "no te pregunta nunca"
        case "auto": effect = "casi nunca te pregunta"
        default: return nil
        }
        return "Tu modo por defecto de Claude Code es «\(mode)»: \(effect), así que la tarjeta no saldrá. Elige otro modo en la sesión para usarla."
    }

    public static func codex(config: String) -> String? {
        // Only the top level counts: keys after the first [table] belong to that table.
        for line in config.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("[") { break }
            let parts = text.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0] == "approval_policy" else { continue }
            let value = parts[1].split(separator: "#").first?.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            guard value == "never" else { return nil }
            return "Codex tiene approval_policy = \"never\": no pide aprobación, así que la tarjeta no saldrá. Usa codex -a on-request para usarla."
        }
        return nil
    }
}
