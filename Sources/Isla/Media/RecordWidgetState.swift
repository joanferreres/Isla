import AppKit
import WidgetKit
import IslandCore

@MainActor final class RecordWidgetState {
    private static let installedBuildKey = "recordWidgetInstalledBuild"

    private struct Track: Encodable {
        let title: String
        let artist: String
        let artwork: Data?
        let playing: Bool
        /// When the song would have started if it never paused, and how long it lasts.
        let startedAt: Date
        let position: Double
        let duration: Double
        let source: String
        /// Turntable colours as RGB.
        let background: UInt32
        let accent: UInt32
        let ink: UInt32
    }

    private var identity: String?
    private var previousArtwork: Data?
    private var wasPlaying = false
    private var startedAt = Date.distantPast
    private var palette: RecordPlayerPalette?

    init(defaults: UserDefaults = .standard) {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              defaults.string(forKey: Self.installedBuildKey) != build else { return }

        if Self.stopStaleExtension() {
            defaults.set(build, forKey: Self.installedBuildKey)
        }
        // LaunchServices updates the extension descriptor asynchronously after an app replacement.
        // Give it time to forget the old bundle before requesting the first new timeline.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            WidgetCenter.shared.reloadTimelines(ofKind: "IslaRecord")
        }
    }

    private static func stopStaleExtension() -> Bool {
        let executable = Bundle.main.bundleURL
            .appendingPathComponent("Contents/PlugIns/IslaWidget.appex/Contents/MacOS/IslaWidget")
            .path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        process.arguments = ["-TERM", "-f", executable]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0 || process.terminationStatus == 1
        } catch {
            return false
        }
    }
    private var written = false
    private var smallArtwork: Data?

    /// Widgets have little memory: big covers used to be dropped, now they are made small.
    static func thumbnail(_ data: Data, side: Int = 320) -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }

    func update(_ state: MediaState) {
        let next = state.snapshot?.trackID
        let playing = state.snapshot?.playing == true
        let colors = UserDefaults.standard.string(forKey: "recordPlayer.palette").flatMap(RecordPlayerPalette.init(rawValue:)) ?? .blue
        let start = Date().addingTimeInterval(-(state.snapshot?.position ?? 0))
        // A jump in the song moves its start; normal playback keeps it where it was.
        let jumped = playing && abs(start.timeIntervalSince(startedAt)) > 4
        guard !written || identity != next || previousArtwork != state.artworkData || wasPlaying != playing
                || jumped || palette != colors else { return }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Isla/Widget", isDirectory: true)
        let url = directory.appendingPathComponent("record.json")
        do {
            if let snapshot = state.snapshot {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let artwork = previousArtwork == state.artworkData && written ? smallArtwork : state.artworkData.flatMap { Self.thumbnail($0) }
                smallArtwork = artwork
                let track = Track(title: snapshot.title, artist: snapshot.artist, artwork: artwork, playing: playing,
                                  startedAt: start, position: snapshot.position, duration: snapshot.duration, source: snapshot.source.title,
                                  background: colors.rgb.background, accent: colors.rgb.accent, ink: colors.rgb.ink)
                try JSONEncoder().encode(track).write(to: url, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            written = true
            identity = next
            previousArtwork = state.artworkData
            wasPlaying = playing
            startedAt = start
            palette = colors
            WidgetCenter.shared.reloadTimelines(ofKind: "IslaRecord")
        } catch {
            // Try again on the next media update.
        }
    }
}
