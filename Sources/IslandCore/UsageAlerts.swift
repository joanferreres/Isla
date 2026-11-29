import Foundation

/// One notice about an AI account's limit.
public struct UsageAlert: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// Crossed 80 % or 95 %.
        case threshold(Int)
        /// Rose `points` in `minutes`, far faster than the window allows.
        case fast(points: Int, minutes: Int)
    }
    public let id = UUID()
    public let source: AlertSource
    public let windowID: String
    public let kind: Kind
    public let usedPercent: Double
    public let resetsAt: Date?
    /// When the window runs out at the current pace; nil if it lasts until its reset.
    public let emptyAt: Date?
    /// Other windows of the same account in the same situation.
    public var others = 0
}

extension UsageAlert {
    /// For "Probar aviso de límite".
    public static func example(_ source: AlertSource, now: Date = Date()) -> UsageAlert {
        UsageAlert(source: source, windowID: source == .codex ? "primary_window" : source == .cursor ? "auto" : "five_hour",
                   kind: .fast(points: 24, minutes: 15), usedPercent: 62,
                   resetsAt: now.addingTimeInterval(3 * 3600), emptyAt: now.addingTimeInterval(24 * 60))
    }
}

/// Follows every limit window over time: decides when to warn and when it will run out.
public struct UsageAlertTracker: Codable, Sendable {
    public static let thresholds = [80, 95]
    static let lookback: TimeInterval = 35 * 60
    static let minimumSpan: TimeInterval = 4 * 60
    static let fastCooldown: TimeInterval = 3600

    struct Sample: Codable, Sendable { var date: Date; var used: Double }
    struct State: Codable, Sendable {
        var samples: [Sample] = []
        var notified: Set<Int> = []
        var lastFast: Date?
        var resetsAt: Date?
    }
    private var states: [String: State] = [:]

    public init() {}

    private static func key(_ source: AlertSource, _ window: String) -> String { "\(source.rawValue)|\(window)" }

    /// Records a fresh reading. With `announce` false (Sin avisos) nothing is marked as told, so the
    /// warning still comes out later if it is still true.
    public mutating func record(_ snapshot: UsageSnapshot, source: AlertSource, announce: Bool, now: Date = Date()) -> UsageAlert? {
        guard now.timeIntervalSince(snapshot.fetchedAt) < 600 else { return nil }
        var alerts: [UsageAlert] = []
        for window in snapshot.windows where window.usedPercent.isFinite {
            let key = Self.key(source, window.id)
            var state = states[key] ?? State()
            if let last = state.samples.last {
                guard snapshot.fetchedAt > last.date else { continue }
                // The window started again: its reset passed, or usage went clearly down.
                if window.usedPercent < last.used - 5 || (state.resetsAt.map { $0 <= snapshot.fetchedAt } ?? false) {
                    state = State()
                }
            }
            state.resetsAt = window.resetsAt
            state.samples.append(Sample(date: snapshot.fetchedAt, used: window.usedPercent))
            state.samples.removeAll { snapshot.fetchedAt.timeIntervalSince($0.date) > 2 * 3600 }
            defer { states[key] = state }
            guard announce else { continue }

            func alert(_ kind: UsageAlert.Kind) -> UsageAlert {
                UsageAlert(source: source, windowID: window.id, kind: kind, usedPercent: window.usedPercent,
                           resetsAt: window.resetsAt, emptyAt: Self.emptyAt(state))
            }
            if let level = Self.thresholds.last(where: { window.usedPercent >= Double($0) }), !state.notified.contains(level) {
                state.notified.formUnion(Self.thresholds.filter { $0 <= level })
                // One warning at a time: it already says when the window runs out.
                state.lastFast = now
                alerts.append(alert(.threshold(level)))
            } else if window.usedPercent < 100, state.lastFast.map({ now.timeIntervalSince($0) > Self.fastCooldown }) ?? true,
                      let burst = Self.burst(state, resetsAt: window.resetsAt, now: snapshot.fetchedAt) {
                state.lastFast = now
                alerts.append(alert(burst))
            }
        }
        guard var worst = alerts.max(by: { Self.severity($0) < Self.severity($1) }) else { return nil }
        worst.others = alerts.count - 1
        return worst
    }

    /// When a window runs out at its recent pace; nil when it lasts or there is not enough data.
    public func emptyAt(_ source: AlertSource, window: String) -> Date? {
        states[Self.key(source, window)].flatMap(Self.emptyAt)
    }

    private static func severity(_ alert: UsageAlert) -> Double {
        switch alert.kind {
        case .threshold(let level): 1000 + Double(level) + alert.usedPercent / 1000
        case .fast(let points, _): Double(points)
        }
    }

    private static func recent(_ state: State) -> (rise: Double, span: TimeInterval, last: Sample)? {
        guard let last = state.samples.last,
              let first = state.samples.first(where: { last.date.timeIntervalSince($0.date) <= lookback }) else { return nil }
        let span = last.date.timeIntervalSince(first.date)
        guard span >= minimumSpan else { return nil }
        return (last.used - first.used, span, last)
    }

    private static func emptyAt(_ state: State) -> Date? {
        guard let pace = recent(state), pace.rise >= 1, pace.last.used < 100 else { return nil }
        let date = pace.last.date.addingTimeInterval((100 - pace.last.used) / (pace.rise / pace.span))
        if let reset = state.resetsAt, date >= reset { return nil }
        return date
    }

    /// Three times the pace that would just last until the reset, and a jump big enough not to be noise.
    private static func burst(_ state: State, resetsAt: Date?, now: Date) -> UsageAlert.Kind? {
        guard let pace = recent(state) else { return nil }
        let minimumRise: Double
        if let resetsAt, resetsAt > now {
            let left = resetsAt.timeIntervalSince(now)
            // A weekly or monthly window moves slowly: a smaller jump already means a lot.
            minimumRise = left > 86_400 ? 5 : 10
            guard pace.rise / pace.span >= 3 * (100 - pace.last.used) / left else { return nil }
        } else {
            minimumRise = 15
        }
        guard pace.rise >= minimumRise else { return nil }
        return .fast(points: Int(pace.rise.rounded()), minutes: max(1, Int((pace.span / 60).rounded())))
    }
}
