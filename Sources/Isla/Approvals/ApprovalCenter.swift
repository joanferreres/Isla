import Foundation
import IslandCore

/// Requests waiting for the user. A request leaves only by a click, by the hook giving up, or by
/// timing out; the last two answer nothing, so the AI app asks in its own window.
@MainActor final class ApprovalCenter: ObservableObject {
    @Published private(set) var pending: [ApprovalRequest] = []
    /// The latest question seen, shown until dismissed or a minute passes.
    @Published private(set) var question: AgentQuestion?
    private var questionTimer: Task<Void, Never>?
    /// Set while a hook waits for this question's answer.
    private var questionReply: ((Data?) -> Void)?
    @Published private(set) var answering = false
    @Published private(set) var answerProblem: String?
    /// The last answer failed for lack of Accessibility: the card offers to grant it.
    @Published private(set) var needsAccessibility = false
    private var pendingAnswer: (question: AgentQuestion, option: String)?
    private var accessTimer: Task<Void, Never>?
    /// Presses the answer in the app; replaced in tests.
    var pressAnswer: (AgentQuestion, String) async -> ClaudeAnswerer.Outcome = { await ClaudeAnswerer.answer(question: $0.text, label: $1) }
    /// The latest limit warning.
    @Published private(set) var usageAlert: UsageAlert?
    private var usageTimer: Task<Void, Never>?
    /// Session whose turn end is already announced by its question.
    private var announced: (session: String, until: Date)?
    var onQuestion: ((AgentQuestion) -> Void)?
    /// False in "Sin avisos": requests are handed straight back to their app.
    var enabled = true { didSet { if !enabled { dismissAll() } } }
    /// True while the user is looking at that AI's app, which asks by itself.
    var isInFront: (AlertSource) -> Bool = { _ in false }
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
            let question = AgentQuestion(permissionPayload: payload)
            Task { @MainActor in
                if let self, let question, self.enabled {
                    connection.watch { Task { @MainActor [weak self] in self?.hookLeft(question) } }
                    self.show(question) { connection.answer($0) }
                    return
                }
                guard let self, let request else { connection.answer(nil); return }
                let id = request.id
                connection.watch { Task { @MainActor [weak self] in self?.resolve(id, nil) } }
                self.submit(request) { connection.answer($0?.hookOutput) }
            }
        }
        if server.start() { self.server = server }
    }

    func show(_ question: AgentQuestion, reply: ((Data?) -> Void)? = nil) {
        guard enabled, !isInFront(question.source) else { reply?(nil); return }
        // The hook and the session log bring the same question: keep the one that can answer, and
        // watch with the one that knows which tool result answers it.
        if reply == nil, questionReply != nil, self.question?.text == question.text { watch(question); return }
        let repeated = self.question?.text == question.text && self.question?.session == question.session
        questionReply?(nil)
        questionReply = reply
        answering = false
        answerProblem = nil
        self.question = question
        announced = question.session.isEmpty ? nil : (question.session, Date().addingTimeInterval(60))
        watch(question)
        if !repeated { onQuestion?(question) }
    }

    /// Takes the card away when the session log shows an answer, or after a minute.
    private func watch(_ question: AgentQuestion) {
        questionTimer?.cancel()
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
    }

    /// The user went to that AI's app: what was waiting here is handed back to it.
    func cameToFront(_ source: AlertSource) {
        if question?.source == source, !answering { dismissQuestion() }
        for request in pending where request.source == source { resolve(request.id, nil) }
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

    /// Answers with one of the options: through the waiting hook, or by pressing the button in the app.
    func answer(_ question: AgentQuestion, with option: String) {
        guard self.question?.id == question.id, !answering else { return }
        if let reply = questionReply, let output = question.hookOutput(answer: option) {
            questionReply = nil
            reply(output)
            dismissQuestion()
            return
        }
        answering = true
        answerProblem = nil
        Task { [weak self] in
            guard let press = self?.pressAnswer else { return }
            let outcome = await press(question, option)
            guard let self, self.question?.id == question.id else { return }
            self.answering = false
            switch outcome {
            case .pressed: self.dismissQuestion()
            case .noPermission:
                self.needsAccessibility = true
                self.pendingAnswer = (question, option)
                self.answerProblem = "Isla necesita permiso de Accesibilidad para pulsar la respuesta en Claude."
            case .notFound: self.answerProblem = "No encuentro esa pregunta en la ventana de Claude. Ábrela para contestar."
            }
        }
    }

    /// Card button: ask macOS for the permission, then send the answer by itself once it is granted.
    func grantAccessibility() {
        AccessibilityAccess.request()
        // Keep the card while the user is in System Settings (it would otherwise go after a minute).
        questionTimer?.cancel()
        answerProblem = "Activa Isla en la lista de Accesibilidad. Si ya aparece activada, desactívala y vuelve a activarla. Contestaré sola en cuanto tenga permiso."
        accessTimer?.cancel()
        accessTimer = Task { [weak self] in
            for _ in 0..<120 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                if AccessibilityAccess.isTrusted {
                    self.needsAccessibility = false
                    self.answerProblem = nil
                    if let pending = self.pendingAnswer, self.question?.id == pending.question.id {
                        self.pendingAnswer = nil
                        self.answer(pending.question, with: pending.option)
                    }
                    return
                }
            }
        }
    }

    private func hookLeft(_ question: AgentQuestion) {
        guard self.question?.id == question.id else { return }
        questionReply = nil
        dismissQuestion()
    }

    func dismissQuestion() {
        questionReply?(nil)
        questionReply = nil
        answering = false
        answerProblem = nil
        needsAccessibility = false
        pendingAnswer = nil
        accessTimer?.cancel()
        questionTimer?.cancel()
        question = nil
    }

    func submit(_ request: ApprovalRequest, reply: @escaping (ApprovalDecision?) -> Void) {
        guard enabled, !isInFront(request.source), pending.count < 10 else { reply(nil); return }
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
