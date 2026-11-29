import Foundation
import IslandCore

/// Stops the music when the plan says so, fading out just before and putting the volume back.
/// Lives outside the window: closing the turntable or a sleeping screen does not cancel it.
@MainActor final class SleepTimer: ObservableObject {
    static let shared = SleepTimer()

    @Published private(set) var plan: SleepPlan?
    @Published private(set) var remaining: TimeInterval?
    @Published private(set) var problem: String?
    private var task: Task<Void, Never>?
    private let tick: Duration

    init(tick: Duration = .seconds(1)) { self.tick = tick }

    func start(_ mode: SleepPlan.Mode, music: AppleMusicService) {
        cancel()
        problem = nil
        var plan = SleepPlan(mode, startedAt: Date(), track: music.state.snapshot?.trackID)
        self.plan = plan
        let tick = tick
        task = Task { [weak self] in
            // macOS slows the timers of background apps down; a timer that must ring on time says so.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Temporizador de música")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var original: Int?
            var level: Int?
            while !Task.isCancelled {
                let snapshot = music.state.snapshot
                let left = plan.secondsLeft(now: Date(), track: snapshot?.trackID,
                                            position: music.displayPosition(at: Date()), duration: snapshot?.duration ?? 0)
                self?.plan = plan
                self?.remaining = left
                if let left {
                    if left <= 0 { break }
                    if left < 12 {
                        if original == nil { original = try? await music.reader.volume(nil) }
                        if let original {
                            let next = Int((Double(original) * left / 12).rounded())
                            if level.map({ abs($0 - next) >= 3 }) ?? true {
                                level = next
                                _ = try? await music.reader.volume(next)
                            }
                        }
                    }
                }
                try? await Task.sleep(for: left.map { $0 < 2 ? min(tick, .milliseconds(150)) : tick } ?? tick)
            }
            let cancelled = Task.isCancelled
            var stopped = true
            if !cancelled { stopped = await music.pauseForCertain() }
            if let original { _ = try? await music.reader.volume(original) }
            guard !cancelled, let self else { return }
            self.plan = nil
            self.remaining = nil
            if !stopped { self.problem = "No se pudo pausar \(music.sourceTitle)." }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        plan = nil
        remaining = nil
    }
}
