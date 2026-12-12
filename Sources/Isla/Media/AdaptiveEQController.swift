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
    /// Karaoke: Isla lowers the lead vocal (needs the engine, so it keeps it running).
    @Published private(set) var karaoke = false

    /// Seconds the sound you hear lags the music app while Isla processes it.
    var playbackDelay: Double { running ? engine.playbackDelay : 0 }
    /// Karaoke voice level: 0 = no lead vocal, 1 = original, up to 1.5 = louder.
    @Published private(set) var karaokeVoice: Double = {
        let saved = UserDefaults.standard.object(forKey: "karaokeVoice") as? Double
        return min(1.5, max(0, saved ?? 0.15))
    }()

    func setKaraokeVoice(_ value: Double) {
        let clamped = min(1.5, max(0, value))
        karaokeVoice = clamped
        UserDefaults.standard.set(clamped, forKey: "karaokeVoice")
        engine.setKaraokeVoice(Float(clamped))
    }

    func setKaraoke(_ on: Bool) {
        guard karaoke != on else { return }
        karaoke = on
        engine.setKaraokeVoice(Float(karaokeVoice))
        engine.setKaraoke(on)
        reconcile()
    }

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
    /// Preset in use, if any.
    @Published private(set) var preset: String?
    private var presetBands: [Double]?
    private let store = SoundProfileStore.shared

    var outputLabel: String { store.corrected(outputMonitor.output).shortLabel }
    private var runningStatus: String { "\(preferences?.value.musicClaudeEQEnabled == true ? "Adaptative" : preset ?? "Manual") · \(outputLabel)" }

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

    private let visualBands = SpectrumBands(count: RecordSpectrumRing.bars / 2)
    func visualLevels() -> [Float]? { running ? engine.visualLevels(visualBands) : nil }

    // MARK: Device profiles

    /// Loads what is saved for the output in use (or starts a profile for it).
    private func useCurrentDevice() {
        guard let preferences else { return }
        let output = outputMonitor.output
        currentDevice = output.uid
        guard let profile = store.use(output, adaptiveByDefault: preferences.value.musicClaudeEQEnabled) else { reconcile(); return }
        apply(profile)
    }

    private func apply(_ profile: SoundProfile) {
        let curve = profile.adaptive ? nil : profile.presetBands
        let saved = profile.adaptive ? profile.learned : curve == nil ? profile.manual : Self.flat
        setPresetState(curve == nil ? nil : profile.preset, curve)
        manual = profile.adaptive || curve != nil ? [:] : Self.dictionary(profile.manual)
        gains = Self.dictionary(curve.map(EqualizerPresets.summary) ?? saved)
        if preferences?.value.musicClaudeEQEnabled != profile.adaptive { preferences?.value.musicClaudeEQEnabled = profile.adaptive }
        if !profile.adaptive { engine.stopAdapting() }
        engine.setGains(saved)
        reconcile()
    }

    /// The "EQ Adaptative" switch in Ajustes speaks for the device in use.
    private func preferenceChanged() {
        guard let preferences else { return }
        let adaptive = preferences.value.musicClaudeEQEnabled
        if let profile = store.profiles[currentDevice], profile.adaptive != adaptive {
            store.update(currentDevice) { $0.adaptive = adaptive; $0.preset = nil; $0.presetBands = nil }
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
        let leavingPreset = preset != nil
        setPresetState(nil, nil)
        manual = [:]
        store.update(currentDevice) { $0.adaptive = true; $0.preset = nil; $0.presetBands = nil }
        if leavingPreset {
            let learned = store.profiles[currentDevice]?.learned ?? Self.flat
            gains = Self.dictionary(learned)
            engine.setGains(learned)
        }
        preferences?.value.musicClaudeEQEnabled = true
        engine.resetAnalysis()
        reconcile()
    }

    func setManual(_ band: MixerBand, _ value: Double) {
        var next = gains
        next[band] = min(12, max(-12, value.rounded()))
        setManual(next)
    }

    func resetFlat() {
        setManual(Dictionary(uniqueKeysWithValues: MixerBand.allCases.map { ($0, 0.0) }))
    }

    private func setManual(_ next: [MixerBand: Double]) {
        setPresetState(nil, nil)
        manual = next
        gains = next
        let values = SpectrumBalance.Gains(bass: next[.bass] ?? 0, mid: next[.mid] ?? 0, treble: next[.treble] ?? 0)
        store.update(currentDevice) { $0.adaptive = false; $0.manual = values; $0.preset = nil; $0.presetBands = nil }
        preferences?.value.musicClaudeEQEnabled = false
        engine.stopAdapting()
        engine.setGains(values)
        reconcile()
    }

    /// Plays through one of Music's curves, applied by Isla's own equalizer.
    func usePreset(_ name: String, bands: [Double]) {
        guard bands.count == EqualizerPresets.frequencies.count else { return }
        manual = [:]
        gains = Self.dictionary(EqualizerPresets.summary(bands))
        store.update(currentDevice) { $0.adaptive = false; $0.preset = name; $0.presetBands = bands }
        preferences?.value.musicClaudeEQEnabled = false
        engine.stopAdapting()
        engine.setGains(Self.flat)
        setPresetState(name, bands)
        reconcile()
    }

    private func setPresetState(_ name: String?, _ bands: [Double]?) {
        if preset != name { preset = name }
        presetBands = bands
        engine.setPreset(bands)
    }

    private static let flat = SpectrumBalance.Gains(bass: 0, mid: 0, treble: 0)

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
        guard value.musicEnabled, let snapshot = music.state.snapshot, adaptive || manualActive || preset != nil || karaoke else {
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
        // With a preset the knobs only describe its curve; the engine itself starts flat.
        let initial = preset != nil ? Self.flat : SpectrumBalance.Gains(bass: gains[.bass] ?? 0, mid: gains[.mid] ?? 0, treble: gains[.treble] ?? 0)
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
