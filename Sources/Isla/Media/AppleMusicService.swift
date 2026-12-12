import SwiftUI
import Combine
import IslandCore

@MainActor final class AppleMusicService: ObservableObject {
    @Published var state = MediaState()
    @Published var error: String?
    @Published var enabled = false
    /// Prefetched playlist neighbours (IDs + raw bytes) when Music can resolve them.
    @Published private(set) var neighborArt = MusicNeighbors()
    /// Decoded covers ready for dual-disc preview — never decode during the gesture.
    @Published private(set) var previousCover: NSImage?
    @Published private(set) var nextCover: NSImage?

    let stream = SystemMediaStream()
    var receivedAt = Date()
    var retryStreamAfter = Date.distantPast
    let reader: any AppleMusicReading
    var timer: Timer?
    var observer: NSObjectProtocol?
    var spotifyObserver: NSObjectProtocol?
    var spotifyLifecycleObservers:[NSObjectProtocol]=[]
    private var permissionDenied = false
    private var refreshing = false
    private var generation = 0
    private var neighborTask: Task<Void, Never>?
    private var coverTrail = RecordCoverTrail()
    private var lastCoverTrackID: String?
    private var pendingNavigation: RecordSwipe?
    private var sourcePreference:MusicSourcePreference = .automatic
    /// Last app that actually played, so the idle play button wakes the right one.
    @Published private(set) var lastPlayedSource: MediaSource? =
        UserDefaults.standard.string(forKey: "lastMusicSource").flatMap(MediaSource.init(rawValue:))
    @Published private(set) var starting = false
    /// Cover known before Music confirms the new track (changer click / swipe).
    private var primedArtwork: (trackID: String, data: Data)?

    init(reader: any AppleMusicReading = MusicSourceBridge()) { self.reader = reader }

    var source:MediaSource? { state.snapshot?.source }
    var sourceTitle:String { source?.title ?? "Música" }

    func setSourcePreference(_ preference:MusicSourcePreference) {
        sourcePreference=preference
        permissionDenied=false
        if enabled {
            if preference == .spotify { stream.stop() }
            else if !stream.start() { startFallbackTimer() }
        }
        Task {
            await reader.setSourcePreference(preference)
            await refresh()
        }
    }

    func connect() {
        guard !enabled else { return }
        permissionDenied = false
        enabled = true
        generation += 1
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in await self?.refresh() } }
        spotifyObserver = DistributedNotificationCenter.default().addObserver(
            forName:NSNotification.Name("com.spotify.client.PlaybackStateChanged"),object:nil,queue:.main
        ) { [weak self] _ in Task { @MainActor in await self?.refresh() } }
        let workspace=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification] {
            spotifyLifecycleObservers.append(workspace.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in
                guard let app=note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == "com.spotify.client" else { return }
                Task { @MainActor in await self?.refresh() }
            })
        }
        stream.onReply = { [weak self] reply in
            guard let self, self.enabled else { return }
            // MediaRemote is a nudge + cover source. Identity always comes from AppleScript
            // so changer / EQ / playlists keep Music persistent IDs.
            Task { @MainActor in
                await self.reader.cacheSystemArtwork(reply)
                await self.refresh()
                if self.state.snapshot?.source == .appleMusic,let data = reply.artwork, let id = self.state.snapshot?.trackID {
                    _ = self.state.acceptArtwork(data, for: id)
                    self.ingestCurrentCover(forceNeighbors: false)
                }
            }
        }
        stream.onStopped = { [weak self] in
            guard let self, self.enabled else { return }
            self.retryStreamAfter = Date().addingTimeInterval(60)
            if self.sourcePreference != .spotify { self.startFallbackTimer() }
            Task { await self.refresh() }
        }
        if sourcePreference != .spotify,!stream.start() { startFallbackTimer() }
        Task { await refresh() }
    }

    func startFallbackTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.enabled else { return }
                if Date() >= self.retryStreamAfter, self.stream.start() {
                    self.timer?.invalidate()
                    self.timer = nil
                    return
                }
                await self.refresh()
            }
        }
        timer?.tolerance = 3
    }

    func displayPosition(at date: Date) -> Double {
        guard let snapshot = state.snapshot, snapshot.position.isFinite else { return 0 }
        let position = max(0, snapshot.position + (snapshot.playing ? max(0, date.timeIntervalSince(receivedAt)) : 0))
        return snapshot.duration.isFinite && snapshot.duration > 0 ? min(snapshot.duration, position) : position
    }

    func pauseForSleep() {
        enabled = false
        generation += 1
        neighborTask?.cancel()
        neighborTask = nil
        timer?.invalidate()
        timer = nil
        stream.stop()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        if let spotifyObserver { DistributedNotificationCenter.default().removeObserver(spotifyObserver) }
        spotifyObserver=nil
        spotifyLifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        spotifyLifecycleObservers=[]
    }

    func disconnect() {
        enabled = false
        stream.stop()
        generation += 1
        neighborTask?.cancel()
        neighborTask = nil
        timer?.invalidate()
        timer = nil
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        if let spotifyObserver { DistributedNotificationCenter.default().removeObserver(spotifyObserver) }
        spotifyObserver=nil
        spotifyLifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        spotifyLifecycleObservers=[]
        state.update(nil)
        neighborArt = MusicNeighbors()
        coverTrail.reset()
        publishCovers()
        lastCoverTrackID = nil
    }

    func refresh() async {
        // -1743 stays latched until disconnect()/connect() so we do not spam Music.
        guard enabled, !refreshing, !permissionDenied else { return }
        refreshing = true
        defer { refreshing = false }
        let current = generation
        guard await reader.isRunning() else {
            state.update(nil)
            neighborArt = MusicNeighbors()
            coverTrail.reset()
            publishCovers()
            error = nil
            return
        }
        do {
            let asked = Date()
            let snapshot = try await reader.read()
            // The player sampled its position while the helper ran (~0.3 s): date it mid-way, not on arrival.
            let sampledAt = asked.addingTimeInterval(Date().timeIntervalSince(asked) / 2)
            guard enabled, current == generation else { return }
            PlaylistRoute.isSpotify = snapshot?.source == .spotify
            if let snapshot, snapshot.playing, lastPlayedSource != snapshot.source {
                lastPlayedSource = snapshot.source
                UserDefaults.standard.set(snapshot.source.rawValue, forKey: "lastMusicSource")
            }
            permissionDenied = false
            let changed = state.snapshot?.trackID != snapshot?.trackID
            let primed: Data? = {
                guard let snapshot, let primedArtwork, primedArtwork.trackID == snapshot.trackID else { return nil }
                return primedArtwork.data
            }()
            state.update(snapshot, primedArtwork: primed)
            if let snapshot, let primedArtwork, primedArtwork.trackID == snapshot.trackID {
                self.primedArtwork = nil
            }
            receivedAt = sampledAt
            error = nil
            // Warm the persistent-ID cache from MediaRemote / changer, then paint without waiting on a helper.
            if let snapshot, state.artworkData == nil || changed {
                await reader.adoptSystemArtwork(for: snapshot.trackID)
                if let quick = await reader.cachedArtwork(trackID: snapshot.trackID) {
                    _ = state.acceptArtwork(quick, for: snapshot.trackID)
                }
            }
            ingestCurrentCover(forceNeighbors: changed || neighborArt.nextTrackID == nil)
            // Prefetch neighbors in parallel with any AppleScript artwork upgrade.
            if changed || neighborArt.nextTrackID == nil || neighborArt.previousTrackID == nil {
                scheduleNeighborPrefetch(generation: current)
            }
            if let snapshot, changed || state.artworkData == nil {
                if let data = try? await reader.artwork(trackID: snapshot.trackID),
                   enabled, current == generation,
                   state.snapshot?.trackID == snapshot.trackID {
                    _ = state.acceptArtwork(data, for: snapshot.trackID)
                    ingestCurrentCover(forceNeighbors: false)
                }
            }
        } catch {
            guard enabled, current == generation else { return }
            self.error = error.localizedDescription
            if (error as? MusicFailure)?.code == -1743 {
                permissionDenied = true
                // Keep last good snapshot; only stop the fallback timer while denied.
                timer?.invalidate()
                timer = nil
                return
            }
            state.update(nil)
            neighborArt = MusicNeighbors()
            coverTrail.reset()
            publishCovers()
        }
    }

    /// Call when the turntable window opens so covers are warm before the first swipe.
    func ensureNeighborCovers() {
        guard enabled, state.snapshot != nil else { return }
        ingestCurrentCover(forceNeighbors: false)
        scheduleNeighborPrefetch(generation: generation)
    }

    private func ingestCurrentCover(forceNeighbors: Bool) {
        guard let snapshot = state.snapshot else { return }
        let image = state.artworkData.flatMap(NSImage.init(data:))
        let keys = RecordCoverTrail.keys(trackID: snapshot.trackID, title: snapshot.title, artist: snapshot.artist)
        let trackChanged = lastCoverTrackID != snapshot.trackID
        let navigation = trackChanged ? pendingNavigation : nil
        coverTrail.land(keys: keys, image: image, navigation: navigation)
        if trackChanged { pendingNavigation = nil }
        lastCoverTrackID = snapshot.trackID
        publishCovers()
        if forceNeighbors || trackChanged {
            scheduleNeighborPrefetch(generation: generation)
        }
    }

    private func scheduleNeighborPrefetch(generation current: Int) {
        neighborTask?.cancel()
        let anchorID = state.snapshot?.trackID
        neighborTask = Task { [reader] in
            guard !Task.isCancelled else { return }
            do {
                let neighbors = try await reader.neighbors()
                guard !Task.isCancelled, enabled, current == generation else { return }
                // Drop stale results if the track moved while AppleScript was working.
                guard state.snapshot?.trackID == anchorID else { return }
                applyNeighbors(neighbors ?? MusicNeighbors())
            } catch {
                guard !Task.isCancelled, enabled, current == generation else { return }
                if state.snapshot?.trackID == anchorID, neighborArt.nextTrackID != nil || neighborArt.previousTrackID != nil {
                    // Keep last good preview covers when a transient Music error happens.
                    return
                }
                neighborArt = MusicNeighbors()
            }
        }
    }

    private func applyNeighbors(_ neighbors: MusicNeighbors) {
        neighborArt = neighbors
        let previousImage = neighbors.previousArtwork.flatMap(NSImage.init(data:))
        let nextImage = neighbors.nextArtwork.flatMap(NSImage.init(data:))
        var previousKeys = Set<String>()
        var nextKeys = Set<String>()
        if let id = neighbors.previousTrackID { previousKeys.insert(id) }
        if let id = neighbors.nextTrackID { nextKeys.insert(id) }
        coverTrail.applyNeighbors(
            previousKeys: previousKeys, previousImage: previousImage,
            nextKeys: nextKeys, nextImage: nextImage
        )
        publishCovers()
    }

    private func publishCovers() {
        previousCover = coverTrail.previousCover
        nextCover = coverTrail.nextCover
    }

    func cue(to progress: Double, trackID: String) {
        guard progress.isFinite, let snapshot = state.snapshot, snapshot.trackID == trackID,
              snapshot.duration.isFinite, snapshot.duration > 0 else { return }
        let position = min(max(0, snapshot.duration - 0.25), max(0, progress) * snapshot.duration)
        send(.cue(seconds: position), trackID: trackID)
    }

    func mixerVolume(_ value: Int? = nil) async throws -> Int {
        guard enabled, !permissionDenied else {
            throw MusicFailure(message: "Conecta una app de música para controlar su volumen.")
        }
        return try await reader.volume(value)
    }

    func shuffle(_ value:Bool?=nil) async throws -> Bool {
        guard enabled,!permissionDenied else { throw MusicFailure(message:"Conecta una app de música para usar el modo aleatorio.") }
        return try await reader.shuffle(value)
    }

    var resumeTarget: MediaSource {
        state.snapshot?.source ?? MediaSource.resumeTarget(preference: sourcePreference, lastPlayed: lastPlayedSource)
    }

    /// Notch play button while nothing plays: resume the paused track, or open the last-used
    /// player in the background and start it.
    func startPlayback() {
        guard enabled, !starting else { return }
        if state.snapshot != nil { send(.play); return }
        let target = resumeTarget
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) else {
            error = target == .spotify ? "Spotify no está instalado en este Mac." : "Apple Music no está disponible."
            return
        }
        starting = true
        error = nil
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        Task {
            defer { starting = false }
            let alreadyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID).isEmpty
            if !alreadyRunning {
                do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration) }
                catch { self.error = error.localizedDescription; return }
            }
            // A freshly launched player ignores AppleScript for a moment; `play` is idempotent, so retry briefly.
            var lastError: Error?
            for attempt in 0..<8 {
                if attempt > 0 || !alreadyRunning { try? await Task.sleep(for: .milliseconds(attempt == 0 ? 1200 : 700)) }
                do {
                    try await reader.play(on: target)
                    await refresh()
                    if state.snapshot?.playing == true { return }
                } catch { lastError = error }
            }
            await refresh()
            if state.snapshot?.playing != true, let lastError { self.error = lastError.localizedDescription }
        }
    }

    func openPreferredPlayer(_ preference:MusicSourcePreference) {
        let bundle:String
        switch preference {
        case .spotify:bundle="com.spotify.client"
        case .appleMusic:bundle="com.apple.Music"
        case .automatic:
            bundle = NSRunningApplication.runningApplications(withBundleIdentifier:"com.spotify.client").isEmpty
                ? "com.apple.Music" : "com.spotify.client"
        }
        guard let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else {
            error = bundle == "com.spotify.client" ? "Spotify no está instalado en este Mac." : "Apple Music no está disponible."
            return
        }
        NSWorkspace.shared.openApplication(at:url,configuration:.init()) { [weak self] _,failure in
            Task { @MainActor in if let failure { self?.error=failure.localizedDescription } }
        }
    }

    /// Call on changer/swipe click with the cover already on the fan so the main disc
    /// never keeps the previous track's art while Music/AppleScript catch up.
    func primeArtwork(_ data: Data?, for trackID: String) {
        guard !trackID.isEmpty, let data, !data.isEmpty else { return }
        primedArtwork = (trackID, data)
        Task { await reader.rememberCachedArtwork(data, for: trackID) }
        if state.snapshot?.trackID == trackID {
            _ = state.acceptArtwork(data, for: trackID)
            ingestCurrentCover(forceNeighbors: false)
        }
    }

    func playPlaylistTrack(_ trackID: String, primedCover: Data? = nil) async throws {
        guard enabled, !permissionDenied else {
            throw MusicFailure(message: "Conecta Apple Music para usar la cinta.")
        }
        if let primedCover {
            primeArtwork(primedCover, for: trackID)
        }
        let playlists = MusicPlaylistService()
        try await playlists.play(trackID: trackID)
        pendingNavigation = nil
        await refresh()
    }

    func send(_ command: MediaCommand, trackID: String? = nil) {
        guard !permissionDenied else { return }
        switch command {
        case .next: pendingNavigation = .next
        case .previous: pendingNavigation = .previous
        default: break
        }
        Task {
            do {
                guard await reader.isRunning() else { state.update(nil); return }
                guard trackID == nil || state.snapshot?.trackID == trackID else { return }
                try await reader.send(command)
                await refresh()
            } catch {
                self.error = error.localizedDescription
                pendingNavigation = nil
            }
        }
    }
}
