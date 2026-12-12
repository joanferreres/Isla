import Foundation

public struct LyricLine: Equatable, Sendable {
    public let time: Double
    public let text: String
    /// Per-word start times, when the lyrics carry them (enhanced LRC `<mm:ss.xx>` tags).
    public let words: [LyricWord]
    public init(time: Double, text: String, words: [LyricWord] = []) {
        self.time = time; self.text = text; self.words = words
    }
}

public struct LyricWord: Equatable, Sendable {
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

    /// 0…1 of the current line's text that has been sung, for the karaoke fill.
    /// The fill follows the voice, not the clock: it advances syllable by syllable over the time the line is
    /// actually sung (singers finish before the next line starts, often long before a break), or word by word
    /// when the lyrics carry word times.
    public func progress(at position: Double, duration: Double) -> Double {
        guard let index = index(at: position) else { return 0 }
        return progress(ofLine: index, at: position, duration: duration)
    }

    /// Fill for one given line (the one on screen), even when `position` has already reached the next line.
    public func progress(ofLine index: Int, at position: Double, duration: Double) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        let line = lines[index]
        guard position >= line.time else { return 0 }
        let next = index + 1 < lines.count ? lines[index + 1].time : max(line.time + 6, duration)
        let end = line.time + Self.sungLength(of: line.text, gap: next - line.time)
        if line.words.count > 1 { return Self.wordProgress(line.words, text: line.text, at: position, end: end) }
        return Self.fraction(of: line.text, at: position, start: line.time, end: end)
    }

    /// How long a line is sung: its syllables at a singing pace, never past the next line
    /// and never stretched across a long instrumental gap.
    static func sungLength(of text: String, gap: Double) -> Double {
        guard gap > 0 else { return 0 }
        // Measured on real songs: ~4–5 syllables a second (0.23 s each) plus a little for the last held note.
        let estimate = max(1.2, Double(syllables(in: text)) * 0.23 + 0.4)
        return min(gap * 0.9, estimate)
    }

    /// Fraction of `text` (weighted by syllables, so short words don't race ahead) sung by `position`.
    static func fraction(of text: String, at position: Double, start: Double, end: Double) -> Double {
        guard end > start else { return position >= start ? 1 : 0 }
        let t = min(1, max(0, (position - start) / (end - start)))
        // Each word gets time in proportion to its syllables, and width in proportion to its characters.
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        guard words.count > 1 else { return t }
        let beats = words.map { Double(max(1, syllables(in: String($0)))) }
        let chars = words.map { Double($0.count) + 1 }
        let totalBeats = beats.reduce(0, +), totalChars = chars.reduce(0, +) - 1
        var beat = t * totalBeats, sung = 0.0
        for (index, weight) in beats.enumerated() {
            if beat <= weight { sung += chars[index] * (beat / weight); break }
            beat -= weight; sung += chars[index]
        }
        return min(1, sung / totalChars)
    }

    static func wordProgress(_ words: [LyricWord], text: String, at position: Double, end: Double) -> Double {
        // Each word plus its following space, so the fraction matches the drawn line.
        let chars = words.map { Double($0.text.count) + 1 }
        let total = Double(max(text.count, 1))
        guard total > 0 else { return 1 }
        var sung = 0.0
        for (index, word) in words.enumerated() {
            guard position >= word.time else { break }
            let wordEnd = index + 1 < words.count ? words[index + 1].time : max(end, word.time + 0.3)
            let share = wordEnd > word.time ? min(1, (position - word.time) / (wordEnd - word.time)) : 1
            sung += chars[index] * share
            if share < 1 { break }
        }
        return min(1, sung / total)
    }

    /// Rough syllable count: groups of vowels (works for Spanish, English and most Latin-script lyrics).
    static func syllables(in text: String) -> Int {
        let vowels = Set("aeiouyáéíóúàèìòùäëïöüâêîôûãõAEIOUYÁÉÍÓÚÀÈÌÒÙÄËÏÖÜÂÊÎÔÛÃÕ")
        var count = 0, inVowel = false
        for character in text {
            let isVowel = vowels.contains(character)
            if isVowel && !inVowel { count += 1 }
            inVowel = isVowel
        }
        return count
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
            let (words, timed) = wordTimes(rest)
            for time in times { result.append(LyricLine(time: time, text: words, words: timed)) }
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Splits `<00:12.30> Hola <00:12.80> mundo` into plain text plus word start times.
    private static func wordTimes(_ line: Substring) -> (String, [LyricWord]) {
        guard line.contains("<") else { return (line.trimmingCharacters(in: .whitespaces), []) }
        var words: [LyricWord] = []
        var plain = ""
        var rest = line
        var pending: Double?
        while !rest.isEmpty {
            if rest.first == "<", let close = rest.firstIndex(of: ">"),
               let time = seconds(rest[rest.index(after: rest.startIndex)..<close]) {
                pending = time
                rest = rest[rest.index(after: close)...]
                continue
            }
            let stop = rest.dropFirst().firstIndex(of: "<") ?? rest.endIndex
            let chunk = String(rest[..<stop])
            plain += chunk
            let word = chunk.trimmingCharacters(in: .whitespaces)
            if let time = pending, !word.isEmpty { words.append(LyricWord(time: time, text: word)) }
            pending = nil
            rest = rest[stop...]
        }
        let text = plain.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return (text, words)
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
