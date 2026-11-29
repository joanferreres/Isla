import Foundation
import IslandCore

enum MixerBand: String, CaseIterable, Sendable {
    case bass, mid, treble

    var title: String {
        switch self {
        case .bass: "Graves"
        case .mid: "Medios"
        case .treble: "Agudos"
        }
    }
}

/// Equalizer presets the user created in Music.
enum MusicPresets {
    static func own() async throws -> [String: [Double]] {
        let text = try await Task.detached { try run() }.value
        return parse(text)
    }

    /// One line per preset: name, then ten bands in hundredths of dB.
    static func parse(_ text: String) -> [String: [Double]] {
        var result: [String: [Double]] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 11, !parts[0].isEmpty, parts[0] != "Manual", !EqualizerPresets.names.contains(parts[0]) else { continue }
            let bands = parts.dropFirst().compactMap { Int($0).map { min(12, max(-12, Double($0) / 100)) } }
            if bands.count == 10 { result[parts[0]] = bands }
        }
        return result
    }

    private static func run() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", """
            tell application "Music"
              set out to ""
              repeat with p in (every EQ preset)
                set row to name of p
                repeat with v in {band 1 of p, band 2 of p, band 3 of p, band 4 of p, band 5 of p, band 6 of p, band 7 of p, band 8 of p, band 9 of p, band 10 of p}
                  set row to row & "|" & ((round (v * 100)) as integer as text)
                end repeat
                set out to out & row & linefeed
              end repeat
              return out
            end tell
            """]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning { process.terminate() }
        return String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
