import Combine
import Foundation
import IslandCore

/// Decides when Isla's own equalizer runs and exposes its state to the UI.
/// Lives for the whole app, so the sound keeps being processed with the notch closed.
@MainActor final class AdaptiveEQController: ObservableObject {
    static let shared = AdaptiveEQController()

    @Published private(set) var gains: [MixerBand: Double] = Dictionary(uniqueKeysWithValues: MixerBand.allCases.map { ($0, 0.0) })
    @Published private(set) var status: String?
    @Published private(set) var running = false
    /// Mirrors the "EQ Adaptative" preference so views outside the mixer can show it.
    @Published private(set) var adaptive = false

    private let engine = AdaptiveEQEngine()
    private let outputMonitor = MusicAudioOutputMonitor()
    private var preferences: PreferencesStore?
    private var music: AppleMusicService?
    private var cancellables = Set<AnyCancellable>()
    private var runningKey: String?
    private var lastTrackID: String?
    private var failedKey: String?
    private var retryTask: Task<Void, Never>?
    /// Gains the user dialled by hand (any non-zero value keeps the engine running).
    private var manual: [MixerBand: Double] = [:]

    /// Output in use, for the profiles list.
    @Published private(set) var currentDevice = ""
    private var runningDevice = ""
    private var presetActive = false
    private let store = SoundProfileStore.shared

    var outputLabel: String { store.corrected(outputMonitor.output).shortLabel }
    private var runningStatus: String { "\(preferences?.value.musicClaudeEQEnabled == true ? "Adaptative" : "Manual") · \(outputLabel)" }

    func configure(preferences: PreferencesStore, music: AppleMusicService) {
        guard self.preferences == nil else { return }
        self.preferences = preferences
        self.music = music
        engine.onAdapt = { [weak self] adapted in
            Task { @MainActor in self?.adopt(adapted) }
        }
        engine.onFormatChange = { [weak self] in
            Task { @MainActor in
                // Let the device settle, then rebuild with the new rate.
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.running else { return }
                self.stopEngine()
                self.reconcile()
            }
        }
        outputMonitor.setActive(true)
        useCurrentDevice()
        // @Published emits before the value is stored: hop to the main queue so the new one is read.
        outputMonitor.$output.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.useCurrentDevice() }.store(in: &cancellables)
        preferences.$value.map { [$0.musicEnabled, $0.musicClaudeEQEnabled] }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.preferenceChanged() }.store(in: &cancellables)
        music.$state.sink { [weak self] _ in self?.reconcile() }.store(in: &cancellables)
        reconcile()
    }

    // MARK: Device profiles

    /// Loads what is saved for the output in use (or starts a profile for it).
    private func useCurrentDevice() {
        guard let preferences else { return }
        let output = outputMonitor.output
        currentDevice = output.uid
        guard !presetActive,
              let profile = store.use(output, adaptiveByDefault: preferences.value.musicClaudeEQEnabled) else { reconcile(); return }
        apply(profile)
    }

    private func apply(_ profile: SoundProfile) {
        let saved = profile.adaptive ? profile.learned : profile.manual
        manual = profile.adaptive ? [:] : Self.dictionary(profile.manual)
        gains = Self.dictionary(saved)
        if preferences?.value.musicClaudeEQEnabled != profile.adaptive { preferences?.value.musicClaudeEQEnabled = profile.adaptive }
        engine.setGains(saved)
        reconcile()
    }

    /// The "EQ Adaptative" switch in Ajustes speaks for the device in use.
    private func preferenceChanged() {
        guard let preferences else { return }
        let adaptive = preferences.value.musicClaudeEQEnabled
        if presetActive {
            guard adaptive else { reconcile(); return }
            presetActive = false
        }
        if let profile = store.profiles[currentDevice], profile.adaptive != adaptive {
            store.update(currentDevice) { $0.adaptive = adaptive }
            if adaptive { engine.resetAnalysis() }
            if let updated = store.profiles[currentDevice] { apply(updated) }
        } else {
            reconcile()
        }
    }

    /// The user corrected what the device is: measure again with the new curve.
    func deviceKindChanged() {
        if adaptive { engine.resetAnalysis() }
        reconcile()
    }

    private static func dictionary(_ gains: SpectrumBalance.Gains) -> [MixerBand: Double] {
        [.bass: gains.bass, .mid: gains.mid, .treble: gains.treble]
    }

    // MARK: Commands from the mixer

    func enableAdaptive() {
        presetActive = false
        manual = [:]
        store.update(currentDevice) { $0.adaptive = true }
        preferences?.value.musicClaudeEQEnabled = true
        engine.resetAnalysis()
        reconcile()
    }

    func setManual(_ band: MixerBand, _ value: Double) {
        presetActive = false
        var next = gains
        next[band] = min(12, max(-12, value.rounded()))
        setManual(next)
    }

    func resetFlat() {
        presetActive = false
        setManual(Dictionary(uniqueKeysWithValues: MixerBand.allCases.map { ($0, 0.0) }))
    }

    private func setManual(_ next: [MixerBand: Double]) {
        manual = next
        gains = next
        let values = SpectrumBalance.Gains(bass: next[.bass] ?? 0, mid: next[.mid] ?? 0, treble: next[.treble] ?? 0)
        store.update(currentDevice) { $0.adaptive = false; $0.manual = values }
        preferences?.value.musicClaudeEQEnabled = false
        engine.setGains(values)
        reconcile()
    }

    /// A preset of Apple Music takes over: Isla stays flat, and the device's own profile is left alone.
    func suspendForPreset() {
        presetActive = true
        manual = [:]
        gains = Dictionary(uniqueKeysWithValues: MixerBand.allCases.map { ($0, 0.0) })
        preferences?.value.musicClaudeEQEnabled = false
        engine.setGains(.init(bass: 0, mid: 0, treble: 0))
        reconcile()
    }

    func resumeAfterPreset() {
        guard presetActive else { return }
        presetActive = false
        useCurrentDevice()
    }

    // MARK: Engine lifecycle

    private func adopt(_ adapted: SpectrumBalance.Gains) {
        // A measurement finished on the previous device must not be saved for this one.
        guard preferences?.value.musicClaudeEQEnabled == true, runningDevice == currentDevice else { return }
        gains = Self.dictionary(adapted)
        store.update(currentDevice) { $0.learned = adapted }
        status = runningStatus
    }

    private func reconcile() {
        guard let preferences, let music else { return }
        let value = preferences.value
        let adaptive = value.musicClaudeEQEnabled
        if self.adaptive != adaptive { self.adaptive = adaptive }
        let manualActive = manual.values.contains { $0 != 0 }
        guard value.musicEnabled, let snapshot = music.state.snapshot, adaptive || manualActive else {
            stopEngine()
            if !adaptive { status = nil }
            return
        }
        let output = store.corrected(outputMonitor.output)
        engine.configure(adaptive: adaptive, bias: output.eqBias)
        if snapshot.trackID != lastTrackID {
            lastTrackID = snapshot.trackID
            if adaptive { engine.resetAnalysis() }
        }
        let bundle = snapshot.source == .spotify ? "com.spotify.client" : "com.apple.Music"
        let key = "\(bundle)|\(output.uid)"
        guard !running || key != runningKey else {
            if status != runningStatus { status = runningStatus }
            return
        }
        // Do not hammer the audio system after a failure for the same app/output.
        guard failedKey != key || snapshot.playing else { return }
        start(bundle: bundle, key: key)
    }

    private func start(bundle: String, key: String) {
        let initial = SpectrumBalance.Gains(bass: gains[.bass] ?? 0, mid: gains[.mid] ?? 0, treble: gains[.treble] ?? 0)
        do {
            try engine.start(bundleID: bundle, initial: initial)
            running = true
            runningKey = key
            failedKey = nil
            retryTask?.cancel()
            runningDevice = outputMonitor.output.uid
            status = runningStatus
        } catch {
            running = false
            runningKey = nil
            failedKey = key
            status = error.localizedDescription
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.reconcile()
        }
    }

    private func stopEngine() {
        retryTask?.cancel()
        guard running else { return }
        engine.stop()
        running = false
        runningKey = nil
    }
}
