import Foundation

/// Enough of an accessibility tree to find a button in it.
public protocol AnswerNode {
    var role: String { get }
    var texts: [String] { get }
    var children: [Self] { get }
    var parent: Self? { get }
}

/// Finds the button that answers a question in the app's window. It only accepts a button that sits
/// next to that very question, so it can never press one of another dialog or conversation.
public enum AnswerButton {
    static let nearby = 8

    public static func find<Node: AnswerNode>(in root: Node, question: String, label: String) -> Node? {
        let wanted = normal(label)
        guard !wanted.isEmpty, !normal(question).isEmpty else { return nil }
        let found = all(root) { $0.role == "AXButton" && matches(spoken($0), wanted) }
            .filter { isBeside($0, question: normal(question)) }
        // Two candidates mean we cannot tell which one is meant.
        return found.count == 1 ? found[0] : nil
    }

    /// The conversation's row in the sidebar, which carries its pending question.
    public static func findRow<Node: AnswerNode>(in root: Node, question: String) -> Node? {
        let wanted = normal(question)
        guard wanted.count > 5 else { return nil }
        let found = all(root) { $0.role == "AXButton" && normal(spoken($0)).contains(wanted) }
        return found.count == 1 ? found[0] : nil
    }

    /// "Sí, publícala ⌘↩" is "Sí, publícala" plus its shortcut.
    static func matches(_ text: String, _ wanted: String) -> Bool {
        let text = normal(text)
        guard text.hasPrefix(wanted) else { return false }
        return text.dropFirst(wanted.count).allSatisfy { " ⌘⏎↩⌥⇧⌃+↵".contains($0) }
    }

    private static func isBeside<Node: AnswerNode>(_ button: Node, question: String) -> Bool {
        var node = button.parent
        for _ in 0..<nearby {
            guard let current = node else { return false }
            // Stop before the whole page: there, everything is "beside" everything.
            if current.role == "AXWebArea" || current.role == "AXWindow" { return false }
            if texts(current).contains(question) { return true }
            node = current.parent
        }
        return false
    }

    private static func texts<Node: AnswerNode>(_ node: Node) -> [String] {
        // Buttons are skipped: a sidebar row repeating the question is not the question itself.
        let own = node.role == "AXButton" ? [] : node.texts.map(normal)
        let below = node.role == "AXButton" ? [] : node.children.flatMap(texts)
        return own + below + (node.role == "AXGroup" || node.role == "AXStaticText" ? [normal(below.joined(separator: " "))] : [])
    }

    private static func spoken<Node: AnswerNode>(_ node: Node) -> String {
        let own = node.texts.first { !$0.isEmpty }
        return own ?? node.children.map(spoken).joined(separator: " ")
    }

    private static func all<Node: AnswerNode>(_ root: Node, _ accepts: (Node) -> Bool) -> [Node] {
        var result: [Node] = [], queue = [root], visited = 0
        while let node = queue.popLast(), visited < 20_000 {
            visited += 1
            if accepts(node) { result.append(node) }
            queue.append(contentsOf: node.children)
        }
        return result
    }

    private static func normal(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
