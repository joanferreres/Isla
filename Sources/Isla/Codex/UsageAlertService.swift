import Foundation
import Combine
import IslandCore

/// Feeds every account's readings to the tracker and hands its warnings to the notch.
@MainActor final class UsageAlertService: ObservableObject {
    static let shared = UsageAlertService()
    private static let storageKey = "usageAlerts"

    @Published private var tracker: UsageAlertTracker
    private let defaults: UserDefaults
    private var subscriptions = Set<AnyCancellable>()
    /// Both switches on: the warnings themselves and a notification mode that shows them.
    var announces: () -> Bool = { false }
    var onAlert: ((UsageAlert) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tracker = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(UsageAlertTracker.self, from: $0) } ?? UsageAlertTracker()
    }

    func watch(codex: CodexUsageService, accounts: AIUsageAccounts) {
        follow(codex.$snapshot, .codex)
        follow(accounts.cursor.$snapshot, .cursor)
        follow(accounts.claude.$snapshot, .claude)
        follow(accounts.antigravity.$snapshot, .antigravity)
    }

    private func follow(_ snapshots: Published<UsageSnapshot?>.Publisher, _ source: AlertSource) {
        snapshots.compactMap { $0 }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.record($0, source: source) }.store(in: &subscriptions)
    }

    func record(_ snapshot: UsageSnapshot, source: AlertSource) {
        let alert = tracker.record(snapshot, source: source, announce: announces())
        if let data = try? JSONEncoder().encode(tracker) { defaults.set(data, forKey: Self.storageKey) }
        if let alert { onAlert?(alert) }
    }

    /// "A este ritmo se agota…" for the detail pages; nil when it lasts or is unknown.
    func forecast(_ source: AlertSource, window: String) -> String? {
        guard let date = tracker.emptyAt(source, window: window), date > Date() else { return nil }
        return "A este ritmo se agota \(UsageAlertText.when(date))"
    }
}

@MainActor enum UsageAlertText {
    static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? "hacia las \(date.formatted(date: .omitted, time: .shortened))"
            : "hacia el \(date.formatted(.dateTime.day().month().hour().minute()))"
    }

    static func label(_ alert: UsageAlert) -> String {
        alert.source == .codex ? CodexView.label(alert.windowID)
            : AIProvider(rawValue: alert.source.rawValue)?.label(alert.windowID) ?? alert.windowID
    }

    static func title(_ alert: UsageAlert) -> String {
        switch alert.kind {
        case .threshold where alert.usedPercent >= 100: "\(alert.source.title): límite agotado"
        case .threshold: "\(alert.source.title): \(Int(alert.usedPercent)) % gastado"
        case .fast: "\(alert.source.title) se está gastando muy rápido"
        }
    }

    static func detail(_ alert: UsageAlert) -> String {
        var lines = [label(alert) + (alert.others > 0 ? " y \(alert.others) más" : "")]
        if case .fast(let points, let minutes) = alert.kind {
            lines.append("Ha subido \(points) puntos en \(minutes) min; llevas el \(Int(alert.usedPercent)) %.")
        }
        if let empty = alert.emptyAt { lines.append("A este ritmo se agota \(when(empty)).") }
        if let reset = alert.resetsAt { lines.append("Se reinicia \(when(reset)).") }
        return lines.joined(separator: "\n")
    }
}
