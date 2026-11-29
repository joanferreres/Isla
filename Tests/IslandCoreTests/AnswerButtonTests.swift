import XCTest
@testable import IslandCore

final class AnswerButtonTests: XCTestCase {
    private final class Tree: AnswerNode {
        let role: String, texts: [String], children: [Tree]
        weak var up: Tree?
        var parent: Tree? { up }
        init(_ role: String, _ text: String? = nil, _ children: [Tree] = []) {
            self.role = role; texts = text.map { [$0] } ?? []; self.children = children
            children.forEach { $0.up = self }
        }
    }
    private func box(_ question: String, _ labels: [String]) -> Tree {
        Tree("AXGroup", nil, [Tree("AXGroup", nil, [Tree("AXStaticText", question)]),
                              Tree("AXGroup", nil, labels.map { Tree("AXButton", nil, [Tree("AXStaticText", $0)]) })])
    }
    private func page(_ parts: [Tree]) -> Tree { Tree("AXWindow", nil, [Tree("AXWebArea", nil, parts)]) }

    func testFindsTheButtonBesideItsQuestion() {
        let root = page([box("¿Publico?", ["Sí, publícala ⌘↩", "Antes lo pruebo"])])
        XCTAssertNotNil(AnswerButton.find(in: root, question: "¿Publico?", label: "Sí, publícala"))
        XCTAssertNotNil(AnswerButton.find(in: root, question: "¿Publico?", label: "Antes lo pruebo"))
        XCTAssertNil(AnswerButton.find(in: root, question: "¿Publico?", label: "Sí"))
    }

    func testNeverPressesAButtonOfAnotherDialog() {
        // Same label, but the question is elsewhere on the page (sidebar, another box).
        let sidebar = Tree("AXButton", "Sesión ¿Publico?")
        XCTAssertNil(AnswerButton.find(in: page([sidebar, box("¿Permitir ejecutar esto?", ["Sí"])]), question: "¿Publico?", label: "Sí"))
        XCTAssertNil(AnswerButton.find(in: page([Tree("AXGroup", nil, [Tree("AXStaticText", "¿Publico?")]), box("¿Permitir?", ["Sí"])]), question: "¿Publico?", label: "Sí"))
    }

    func testAmbiguityPressesNothing() {
        XCTAssertNil(AnswerButton.find(in: page([box("¿Publico?", ["Sí"]), box("¿Publico?", ["Sí"])]), question: "¿Publico?", label: "Sí"))
    }

    func testSidebarRowIsFoundByItsQuestion() {
        XCTAssertNotNil(AnswerButton.findRow(in: page([Tree("AXButton", "Isla ¿Publico todo?")]), question: "¿Publico todo?"))
        XCTAssertNil(AnswerButton.findRow(in: page([]), question: "¿Publico todo?"))
    }
}
