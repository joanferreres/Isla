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
        XCTAssertEqual(lyrics.progress(at: 15, duration: 60), 0.5, accuracy: 0.001)
        XCTAssertEqual(lyrics.progress(at: 45, duration: 60), 0.5, accuracy: 0.001)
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
