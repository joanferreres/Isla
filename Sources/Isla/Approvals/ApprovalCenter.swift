import Foundation
import IslandCore

/// Requests waiting for the user. A request leaves only by a click, by the hook giving up, or by
/// timing out; the last two answer nothing, so the AI app asks in its own window.
@MainActor final class ApprovalCenter: ObservableObject {
    @Published private(set) var pending: [ApprovalRequest] = []
    /// The latest question seen, shown until dismissed or a minute passes.
    @Published private(set) var question: AgentQuestion?
    private var questionTimer: Task<Void, Never>?
    var onQuestion: ((AgentQuestion) -> Void)?
    /// False in "Sin avisos": requests are handed straight back to their app.
    var enabled = true { didSet { if !enabled { dismissAll() } } }
    var onArrival: ((ApprovalRequest) -> Void)?

    private let timeout: Duration
    private var replies: [UUID: (ApprovalDecision?) -> Void] = [:]
    private var timers: [UUID: Task<Void, Never>] = [:]
    private var server: ApprovalServer?

    init(timeout: Duration = .seconds(90)) { self.timeout = timeout }

    func listen(path: String = ApprovalSocket.defaultPath) {
        guard server == nil else { return }
        let server = ApprovalServer(path: path) { [weak self] source, payload, connection in
            let request = ApprovalRequest(payload: payload, source: source)
            let question = AgentQuestion(payload: payload, source: source)
            Task { @MainActor in
                if let question { connection.answer(nil); self?.show(question); return }
                guard let self, let request else { connection.answer(nil); return }
                let id = request.id
                connection.watch { Task { @MainActor [weak self] in self?.resolve(id, nil) } }
                self.submit(request) { connection.answer($0?.hookOutput) }
            }
        }
        if server.start() { self.server = server }
    }

    func show(_ question: AgentQuestion) {
        guard enabled else { return }
        self.question = question
        questionTimer?.cancel()
        questionTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.dismissQuestion()
        }
        onQuestion?(question)
    }

    func dismissQuestion() {
        questionTimer?.cancel()
        question = nil
    }

    func submit(_ request: ApprovalRequest, reply: @escaping (ApprovalDecision?) -> Void) {
        guard enabled, pending.count < 10 else { reply(nil); return }
        pending.append(request)
        replies[request.id] = reply
        let id = request.id, timeout = timeout
        timers[id] = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.resolve(id, nil)
        }
        onArrival?(request)
    }

    func resolve(_ id: UUID, _ decision: ApprovalDecision?) {
        guard let reply = replies.removeValue(forKey: id) else { return }
        timers.removeValue(forKey: id)?.cancel()
        pending.removeAll { $0.id == id }
        reply(decision)
    }

    func dismissAll() {
        dismissQuestion()
        for request in pending { resolve(request.id, nil) }
    }

    func stop() {
        dismissAll()
        server?.stop()
        server = nil
    }
}
