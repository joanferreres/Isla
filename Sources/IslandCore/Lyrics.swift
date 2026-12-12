import Foundation

public struct LyricLine: Equatable, Sendable {
    public let time: Double
    public let text: String
    public init(time: Double, text: String) { self.time = time; self.text = text }
}

/// Lyrics for one track: time-synced lines when available, otherwise plain text.
public struct Lyrics: Equatable, Sendable {
    public var lines: [LyricLine]
    public var plain: [String]
    public var instrumental: Bool
    public init(lines: [LyricLine] = [], plain: [String] = [], instrumental: Bool = false) {
        self.lines = lines; self.plain = plain; self.instrumental = instrumental
    }
    public var synced: Bool { !lines.isEmpty }
    public var isEmpty: Bool { lines.isEmpty && plain.isEmpty }

    /// Index of the line being sung at `position` (nil before the first line).
    public func index(at position: Double) -> Int? {
        guard let first = lines.first, position >= first.time else { return nil }
        var low = 0, high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].time <= position { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// 0…1 through the current line, for the karaoke fill.
    public func progress(at position: Double, duration: Double) -> Double {
        guard let index = index(at: position) else { return 0 }
        let start = lines[index].time
        let end = index + 1 < lines.count ? lines[index + 1].time : max(start + 4, duration)
        guard end > start else { return 1 }
        return min(1, max(0, (position - start) / (end - start)))
    }
}

public enum LRC {
    /// Parses `[mm:ss.xx] text` lines (several tags per line allowed; metadata tags ignored).
    public static func parse(_ text: String) -> [LyricLine] {
        var result: [LyricLine] = []
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let seconds = seconds(tag) { times.append(seconds) }
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for time in times { result.append(LyricLine(time: time, text: words)) }
        }
        return result.sorted { $0.time < $1.time }
    }

    private static func seconds(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]),
              let secs = Double(parts[1].replacingOccurrences(of: ",", with: ".")) else { return nil }
        return minutes * 60 + secs
    }
}

/// One LRCLIB record (https://lrclib.net/docs).
public struct LRCLIBRecord: Decodable, Equatable, Sendable {
    public var trackName: String?
    public var artistName: String?
    public var duration: Double?
    public var instrumental: Bool?
    public var plainLyrics: String?
    public var syncedLyrics: String?

    public init(trackName: String? = nil, artistName: String? = nil, duration: Double? = nil, instrumental: Bool? = nil, plainLyrics: String? = nil, syncedLyrics: String? = nil) {
        self.trackName = trackName; self.artistName = artistName; self.duration = duration
        self.instrumental = instrumental; self.plainLyrics = plainLyrics; self.syncedLyrics = syncedLyrics
    }

    public var lyrics: Lyrics {
        let lines = syncedLyrics.map(LRC.parse) ?? []
        let plain = (plainLyrics ?? "").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        return Lyrics(lines: lines, plain: lines.isEmpty ? plain : [], instrumental: instrumental == true)
    }

    /// From search results: prefer synced lyrics, then the closest length (within 8 s).
    public static func best(_ records: [LRCLIBRecord], duration: Double) -> LRCLIBRecord? {
        let usable = records.filter { record in
            guard record.instrumental == true || record.syncedLyrics?.isEmpty == false || record.plainLyrics?.isEmpty == false else { return false }
            guard duration > 0, let length = record.duration else { return true }
            return abs(length - duration) <= 8
        }
        return usable.min { a, b in
            let aSynced = a.syncedLyrics?.isEmpty == false, bSynced = b.syncedLyrics?.isEmpty == false
            if aSynced != bSynced { return aSynced }
            return abs((a.duration ?? duration) - duration) < abs((b.duration ?? duration) - duration)
        }
    }
}

/// Karaoke: lowers the lead vocal, which is mixed in the centre of a stereo track.
/// Keeps the sides untouched and the centre's bass (kick, bass line), and leaves `voice` of the rest
/// (0 = no lead vocal, 1 = original, above 1 = louder). Changes glide, so moving the slider never clicks.
public struct VocalReducer: Sendable {
    public var voice: Float
    private var applied: Float
    private var lowLeft: Float = 0
    private var lowRight: Float = 0
    private let alpha: Float

    public init(voice: Float = 0.15, sampleRate: Double = 48_000, bassCutoff: Double = 180) {
        self.voice = voice
        applied = voice
        let dt = 1 / sampleRate, rc = 1 / (2 * Double.pi * bassCutoff)
        alpha = Float(dt / (rc + dt))
    }

    public mutating func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        for index in 0..<frames {
            applied += (voice - applied) * 0.0005
            let l = left[index], r = right[index]
            let mid = (l + r) * 0.5, side = (l - r) * 0.5
            // Low-passed centre = bass to keep at full level.
            lowLeft += alpha * (mid - lowLeft)
            lowRight += alpha * (lowLeft - lowRight)
            let bass = lowRight
            let centre = bass + (mid - bass) * applied
            left[index] = min(1, max(-1, centre + side))
            right[index] = min(1, max(-1, centre - side))
        }
    }
}
