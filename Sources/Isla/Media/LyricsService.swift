import Foundation
import IslandCore

/// Fetches lyrics from LRCLIB (lrclib.net) for the track on the turntable.
/// Only queried while the lyrics panel is open; sends title, artist, album-less duration.
@MainActor final class LyricsService: ObservableObject {
    static let shared = LyricsService()

    enum Phase: Equatable { case idle, loading, ready(Lyrics), missing, failed(String) }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var trackID: String?

    private var cache: [String: Lyrics?] = [:]
    /// Per-song timing correction (seconds, + = lines earlier), for LRCLIB versions that do not match.
    @Published private(set) var offsets: [String: Double] =
        (UserDefaults.standard.dictionary(forKey: "lyricsOffsets") as? [String: Double]) ?? [:]

    func offset(for trackID: String?) -> Double { trackID.flatMap { offsets[$0] } ?? 0 }

    func nudge(_ trackID: String?, by delta: Double) {
        guard let trackID else { return }
        let value = ((offset(for: trackID) + delta) * 10).rounded() / 10
        if value == 0 { offsets[trackID] = nil } else { offsets[trackID] = max(-10, min(10, value)) }
        if offsets.count > 300 { offsets = [trackID: offsets[trackID] ?? 0] }
        UserDefaults.standard.set(offsets, forKey: "lyricsOffsets")
    }
    private var task: Task<Void, Never>?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.httpAdditionalHeaders = ["User-Agent": "Isla (macOS notch app)"]
        return URLSession(configuration: configuration)
    }()

    func load(_ snapshot: MediaSnapshot?) {
        guard let snapshot, !snapshot.title.isEmpty else {
            task?.cancel(); trackID = nil; phase = .idle; return
        }
        guard snapshot.trackID != trackID || phase == .idle else { return }
        task?.cancel()
        trackID = snapshot.trackID
        if let cached = cache[snapshot.trackID] {
            phase = cached.map(Phase.ready) ?? .missing
            return
        }
        phase = .loading
        let id = snapshot.trackID
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let lyrics = try await self.fetch(title: snapshot.title, artist: snapshot.artist, duration: snapshot.duration)
                guard !Task.isCancelled, self.trackID == id else { return }
                self.remember(id, lyrics)
                self.phase = lyrics.map(Phase.ready) ?? .missing
            } catch {
                guard !Task.isCancelled, self.trackID == id else { return }
                self.phase = .failed("No se pudo cargar la letra. Revisa la conexión.")
            }
        }
    }

    func retry(_ snapshot: MediaSnapshot?) {
        if let id = snapshot?.trackID { cache[id] = nil }
        trackID = nil
        load(snapshot)
    }

    /// Tests and previews: show these lyrics for `trackID` without the network.
    func present(_ lyrics: Lyrics, for trackID: String) {
        task?.cancel(); self.trackID = trackID; cache[trackID] = lyrics; phase = .ready(lyrics)
    }

    private func remember(_ id: String, _ lyrics: Lyrics?) {
        if cache.count > 60 { cache.removeAll() }
        cache[id] = lyrics
    }

    private func fetch(title: String, artist: String, duration: Double) async throws -> Lyrics? {
        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)]
        if duration > 0 { exact.queryItems?.append(.init(name: "duration", value: String(Int(duration.rounded())))) }
        let (data, response) = try await session.data(from: exact.url!)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, let record = try? JSONDecoder().decode(LRCLIBRecord.self, from: data) {
            let lyrics = record.lyrics
            if !lyrics.isEmpty || lyrics.instrumental { return lyrics }
        } else if status != 404 {
            throw URLError(.badServerResponse)
        }
        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)]
        let (found, _) = try await session.data(from: search.url!)
        let records = (try? JSONDecoder().decode([LRCLIBRecord].self, from: found)) ?? []
        guard let best = LRCLIBRecord.best(records, duration: duration) else { return nil }
        let lyrics = best.lyrics
        return lyrics.isEmpty && !lyrics.instrumental ? nil : lyrics
    }
}
