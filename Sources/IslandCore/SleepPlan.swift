import Foundation

/// When the music should stop: after some minutes, or after some songs.
public struct SleepPlan: Sendable, Equatable {
    public enum Mode: Sendable, Equatable { case minutes(Int), songs(Int) }
    public let mode: Mode
    private let startedAt: Date
    private var track: String?
    /// Songs still to finish, counting the one playing.
    public private(set) var songsLeft: Int

    public init(_ mode: Mode, startedAt: Date, track: String?) {
        self.mode = mode
        self.startedAt = startedAt
        self.track = track
        if case .songs(let count) = mode { songsLeft = max(1, count) } else { songsLeft = 0 }
    }

    public var endsAt: Date? {
        if case .minutes(let minutes) = mode { return startedAt.addingTimeInterval(Double(minutes) * 60) }
        return nil
    }

    /// Seconds left; nil while whole songs remain or the player says nothing.
    public mutating func secondsLeft(now: Date, track current: String?, position: Double, duration: Double) -> Double? {
        if let endsAt { return max(0, endsAt.timeIntervalSince(now)) }
        guard let current else { return nil }
        if track == nil { track = current }
        if current != track {
            track = current
            songsLeft -= 1
            if songsLeft <= 0 { return 0 }
        }
        guard songsLeft == 1, duration > 0 else { return nil }
        // Half a second early, or the next song would be heard starting.
        return max(0, duration - position - 0.6)
    }
}
