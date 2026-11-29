import Foundation
import IslandCore

/// Requests waiting for the user. A request leaves only by a click, by the hook giving up, or by
/// timing out; the last two answer nothing, so the AI app asks in its own window.
@MainActor final class ApprovalCenter: ObservableObject {
    @Published private(set) var pending: [ApprovalRequest] = []
    /// The latest question seen, shown until dismissed or a minute passes.
    @Published private(set) var question: AgentQuestion?
    private var questionTimer: Task<Void, Never>?
    /// The latest limit warning.
    @Published private(set) var usageAlert: UsageAlert?
    private var usageTimer: Task<Void, Never>?
    /// Session whose turn end is already announced by its question.
    private var announced: (session: String, until: Date)?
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
        announced = question.session.isEmpty ? nil : (question.session, Date().addingTimeInterval(60))
        questionTimer = Task { [weak self] in
            let watcher = question.transcript.map(TranscriptWatcher.init)
            for _ in 0..<60 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let lines = await watcher?.newLines() ?? []
                if Task.isCancelled { return }
                if lines.contains(where: question.isAnswered) { break }
            }
            self?.dismissQuestion()
        }
        onQuestion?(question)
    }

    func show(_ alert: UsageAlert) {
        guard enabled else { return }
        usageAlert = alert
        usageTimer?.cancel()
        usageTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.dismissUsageAlert()
        }
    }

    func dismissUsageAlert() {
        usageTimer?.cancel()
        usageAlert = nil
    }

    /// True once for the end of a turn that has just shown its question, so it does not alert twice.
    func consumeAnnounced(session: String) -> Bool {
        guard let announced, announced.session == session, Date() < announced.until else { return false }
        self.announced = nil
        return true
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
        dismissUsageAlert()
        for request in pending { resolve(request.id, nil) }
    }

    func stop() {
        dismissAll()
        server?.stop()
        server = nil
    }
}

/// Reads what is appended to a session log after it was created.
actor TranscriptWatcher {
    private let url: URL
    private var offset: UInt64
    private var buffer = JSONLineBuffer()

    init(_ url: URL) {
        self.url = url
        offset = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value ?? 0
    }

    func newLines() -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.read(upToCount: 4 * 1024 * 1024), !data.isEmpty else { return [] }
        offset += UInt64(data.count)
        return buffer.append(data)
    }
}
