import AppKit
import ApplicationServices
import IslandCore

private struct AXNode: AnswerNode {
    let element: AXUIElement
    var role: String { value(kAXRoleAttribute) as? String ?? "" }
    var texts: [String] { [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { value($0) as? String } }
    var children: [AXNode] { (value(kAXChildrenAttribute) as? [AXUIElement] ?? []).map(AXNode.init) }
    var parent: AXNode? {
        guard let parent = value(kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
        return AXNode(element: parent as! AXUIElement)
    }
    func value(_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
    }
    func press() -> Bool { AXUIElementPerformAction(element, kAXPressAction as CFString) == .success }
}

/// Presses, in Claude's window, the answer the user clicked on Isla's card.
enum ClaudeAnswerer {
    enum Outcome: Equatable { case pressed, noPermission, notFound }

    static func answer(question: String, label: String) async -> Outcome {
        await Task.detached { run(question: question, label: label, pressing: true) }.value
    }

    static func run(question: String, label: String, pressing: Bool) -> Outcome {
        guard AXIsProcessTrusted() else { return .noPermission }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first else { return .notFound }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        // Electron builds its accessibility tree only when asked, and takes a moment.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var opened = false
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            for window in (AXNode(element: root).value(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXNode.init) {
                if let button = AnswerButton.find(in: window, question: question, label: label) {
                    return !pressing || button.press() ? .pressed : .notFound
                }
                // The question may be in another conversation: open it once, then look again.
                if !opened, pressing, Date() > deadline.addingTimeInterval(-4),
                   let row = AnswerButton.findRow(in: window, question: question) {
                    opened = row.press()
                }
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return .notFound
    }
}
