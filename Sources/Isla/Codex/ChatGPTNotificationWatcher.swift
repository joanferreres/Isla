import AppKit
import Combine
import IslandCore

/// ChatGPT's chats live on OpenAI's servers and leave no local log, but the app posts a macOS
/// notification when one needs attention. Only the moment is read, from the system log; the log
/// does not carry the notification's text.
@MainActor final class ChatGPTNotificationWatcher {
    static let bundleID = "com.openai.codex"
    var onNotification: (() -> Void)?
    var enabled = false { didSet { if enabled != oldValue { reconcile() } } }
    private let arguments: [String]
    private let isAppRunning: () -> Bool
    private var process: Process?
    /// Closing it ends the reader, also when Isla is killed.
    private var leash: Pipe?
    private var retry: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()

    /// `command` replaces the system log in tests.
    init(command: [String]? = nil, isAppRunning: (() -> Bool)? = nil) {
        arguments = command ?? [
            "/usr/bin/log", "stream", "--style", "compact", "--predicate",
            #"process == "usernoted" AND category == "application" AND eventMessage BEGINSWITH "Delivering <NotificationRecord" AND eventMessage CONTAINS "com.openai.codex""#,
        ]
        self.isAppRunning = isAppRunning ?? { !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty }
        let center = NSWorkspace.shared.notificationCenter
        Publishers.Merge(center.publisher(for: NSWorkspace.didLaunchApplicationNotification),
                         center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Self.bundleID }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }.store(in: &subscriptions)
    }

    nonisolated static func isDelivery(_ line: String) -> Bool {
        // The reader's first lines repeat the filter itself.
        line.first?.isNumber == true && line.contains(#"Delivering <NotificationRecord app:"com.openai.codex""#)
    }

    private func reconcile() {
        retry?.cancel()
        if enabled, isAppRunning() { start() } else { stop() }
    }

    private func start() {
        guard process == nil else { return }
        let process = Process(), output = Pipe(), leash = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #""$@" & exec 1>&-; read x; kill $!"#, "sh"] + arguments
        process.standardInput = leash
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let lines = LineSplitter()
        output.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                Task { @MainActor [weak self, weak process] in self?.ended(process) }
            } else if lines.append(data).contains(where: Self.isDelivery) {
                Task { @MainActor [weak self] in if self?.process != nil { self?.onNotification?() } }
            }
        }
        do { try process.run() } catch { output.fileHandleForReading.readabilityHandler = nil; return }
        self.process = process
        self.leash = leash
    }

    /// The reader died by itself: try again later.
    private func ended(_ finished: Process?) {
        guard let process, process === finished else { return }
        stop()
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            self?.reconcile()
        }
    }

    func stop() {
        try? leash?.fileHandleForWriting.close()
        leash = nil
        process = nil
    }
}

private final class LineSplitter: @unchecked Sendable {
    private var buffer = JSONLineBuffer()
    func append(_ data: Data) -> [String] { buffer.append(data).map { String(decoding: $0, as: UTF8.self) } }
}
