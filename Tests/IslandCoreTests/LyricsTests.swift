import XCTest
@testable import IslandCore

final class LyricsTests: XCTestCase {
    func testParsesTimedLinesAndSkipsMetadata() {
        let lines = LRC.parse("[ar:Someone]\n[00:12.50] Hola\n[01:02.00][00:05.00] Coro\n[00:20.00]\n")
        XCTAssertEqual(lines.map(\.time), [5, 12.5, 20, 62])
        XCTAssertEqual(lines.map(\.text), ["Coro", "Hola", "", "Coro"])
    }
    func testCurrentLineAndProgress() {
        let lyrics = Lyrics(lines: [.init(time: 10, text: "a"), .init(time: 20, text: "b"), .init(time: 30, text: "c")])
        XCTAssertNil(lyrics.index(at: 5))
        XCTAssertEqual(lyrics.index(at: 10), 0)
        XCTAssertEqual(lyrics.index(at: 25), 1)
        XCTAssertEqual(lyrics.index(at: 400), 2)
        // A one-syllable line is sung in ~1.2 s, not stretched over the 10 s until the next line.
        XCTAssertEqual(lyrics.progress(at: 10.6, duration: 60), 0.5, accuracy: 0.01)
        XCTAssertEqual(lyrics.progress(at: 15, duration: 60), 1)
    }
    func testFillFinishesBeforeTheNextLineAndSkipsInstrumentalGaps() {
        // Real line from LRCLIB: 14 syllables sung in about 3 s, next line 4.2 s later.
        let text = "Qué casualidad fue encontrarte justo acá"
        let lyrics = Lyrics(lines: [.init(time: 0, text: text), .init(time: 4.2, text: "otra"), .init(time: 20, text: "fin")])
        XCTAssertEqual(lyrics.progress(at: 3.65, duration: 60), 1, accuracy: 0.001) // ~3.6 s, before the next line
        XCTAssertGreaterThan(lyrics.progress(at: 1.8, duration: 60), 0.35)
        XCTAssertLessThan(lyrics.progress(at: 1.8, duration: 60), 0.65)
        // Past the next line's start, the previous line stays full instead of resetting.
        XCTAssertEqual(lyrics.progress(ofLine: 0, at: 4.3, duration: 60), 1)
        XCTAssertEqual(lyrics.progress(ofLine: 1, at: 4.1, duration: 60), 0)
        // "otra" then 17 s of guitar: the fill finishes with the voice, not with the guitar.
        XCTAssertEqual(lyrics.progress(at: 6, duration: 60), 1)
    }
    func testSyllableWeightingKeepsLongWordsSlow() {
        // "sí" (1 syllable) then "corazón" (3): after a quarter of the time only "sí " is lit.
        let fraction = Lyrics.fraction(of: "sí corazón", at: 0.25, start: 0, end: 1)
        XCTAssertEqual(fraction, 3.0 / 10.0, accuracy: 0.01)
    }
    func testEnhancedLRCWordTimes() {
        let lines = LRC.parse("[00:10.00] <00:10.00> Hola <00:11.00> mundo <00:13.00>")
        XCTAssertEqual(lines.first?.text, "Hola mundo")
        XCTAssertEqual(lines.first?.words.map(\.time), [10, 11])
        let lyrics = Lyrics(lines: lines + [.init(time: 20, text: "x")])
        XCTAssertEqual(lyrics.progress(at: 10.5, duration: 60), 0.25, accuracy: 0.01) // half of "Hola"
        XCTAssertEqual(lyrics.progress(at: 11, duration: 60), 0.5, accuracy: 0.01)
    }
    func testSyllableCount() {
        XCTAssertEqual(Lyrics.syllables(in: "corazón"), 3)
        XCTAssertEqual(Lyrics.syllables(in: "te quiero"), 3)
        XCTAssertEqual(Lyrics.syllables(in: "♪"), 0)
    }
    func testDecodesRecordPreferringSyncedLyrics() throws {
        let json = #"{"trackName":"T","artistName":"A","duration":200,"instrumental":false,"plainLyrics":"x\ny","syncedLyrics":"[00:01.00] x"}"#
        let record = try JSONDecoder().decode(LRCLIBRecord.self, from: Data(json.utf8))
        XCTAssertTrue(record.lyrics.synced)
        XCTAssertTrue(record.lyrics.plain.isEmpty)
        XCTAssertEqual(LRCLIBRecord(plainLyrics: "x\ny").lyrics.plain, ["x", "y"])
    }
    func testBestSearchResultPrefersSyncedAndCloseLength() {
        let far = LRCLIBRecord(duration: 300, syncedLyrics: "[00:01.00] far")
        let plain = LRCLIBRecord(duration: 200, plainLyrics: "p")
        let synced = LRCLIBRecord(duration: 204, syncedLyrics: "[00:01.00] s")
        XCTAssertEqual(LRCLIBRecord.best([far, plain, synced], duration: 201), synced)
        XCTAssertEqual(LRCLIBRecord.best([far, plain], duration: 201), plain)
        XCTAssertNil(LRCLIBRecord.best([far], duration: 201))
    }
    func testVocalReducerRemovesCentreKeepsSides() {
        var reducer = VocalReducer(voice: 0, sampleRate: 48_000)
        // High-frequency centre signal (a "voice") plus a hard-left instrument.
        var left = (0..<4800).map { Float(sin(Double($0) * 2 * .pi * 2000 / 48_000)) + 0.5 }
        var right = (0..<4800).map { Float(sin(Double($0) * 2 * .pi * 2000 / 48_000)) }
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
            reducer.process(left: l.baseAddress!, right: r.baseAddress!, frames: 4800)
        } }
        let tail = 2400..<4800
        let voiceLeft = tail.map { abs(left[$0] - right[$0]) }.max()!
        XCTAssertEqual(voiceLeft, 0.5, accuracy: 0.01) // side (the instrument) survives
        let centrePeak = tail.map { abs(left[$0] + right[$0]) / 2 }.max()!
        XCTAssertLessThan(centrePeak, 0.4) // the 2 kHz centre "voice" is mostly gone
    }
}

final class VocalReducerLevelTests: XCTestCase {
    func testVoiceAboveOneBoostsCentreWithoutClipping() {
        var reducer = VocalReducer(voice: 1.5, sampleRate: 48_000)
        var left = [Float](repeating: 0, count: 4800), right = [Float](repeating: 0, count: 4800)
        for i in 0..<4800 { let v = Float(sin(Double(i) * 2 * .pi * 2000 / 48_000)) * 0.9; left[i] = v; right[i] = v }
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
            reducer.process(left: l.baseAddress!, right: r.baseAddress!, frames: 4800)
        } }
        let peak = left[2400...].map(abs).max()!
        XCTAssertGreaterThan(peak, 0.95)
        XCTAssertLessThanOrEqual(peak, 1)
    }
    func testVoiceChangeGlidesInsteadOfJumping() {
        var reducer = VocalReducer(voice: 1, sampleRate: 48_000)
        reducer.voice = 0
        var left = [Float](repeating: 0, count: 64), right = [Float](repeating: 0, count: 64)
        for i in 0..<64 { let v = Float(sin(Double(i) * 2 * .pi * 2000 / 48_000)) * 0.5; left[i] = v; right[i] = v }
        let before = left
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
            reducer.process(left: l.baseAddress!, right: r.baseAddress!, frames: 64)
        } }
        // Right after the change the voice is still almost all there (no click).
        XCTAssertEqual(left[10], before[10], accuracy: 0.05)
    }
}
