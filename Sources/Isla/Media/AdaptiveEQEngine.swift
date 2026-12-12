import AVFoundation
import AppKit
import AudioToolbox
import CoreAudio
import IslandCore
import os

/// Fixed-size stereo ring buffer shared between a Core Audio IOProc (writer) and a reader.
final class StereoRing: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    /// Raw memory: a Swift array checks uniqueness on every write, too slow for the audio thread.
    private let storage: UnsafeMutablePointer<Float>
    private var readPos = 0
    private var writePos = 0
    private var primed = false
    /// Cushion before playing (seconds). Grows after each underrun, so a Bluetooth output that
    /// pulls in big uneven chunks stops stuttering after the first hiccup instead of every few seconds.
    private var cushion = 0.12
    static let minCushion = 0.12, maxCushion = 0.4

    init(frames: Int) {
        capacity = frames
        storage = .allocate(capacity: frames * 2)
        storage.initialize(repeating: 0, count: frames * 2)
    }

    deinit { storage.deallocate() }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        readPos = 0; writePos = 0; primed = false; cushion = Self.minCushion
    }

    var currentCushion: Double { lock.lock(); defer { lock.unlock() }; return cushion }

    /// `samples` is interleaved L,R.
    func write(_ samples: UnsafePointer<Float>, frames: Int) {
        lock.lock(); defer { lock.unlock() }
        if writePos - readPos + frames > capacity { readPos = writePos + frames - capacity }
        for frame in 0..<frames {
            let slot = (writePos + frame) % capacity
            storage[slot * 2] = samples[frame * 2]
            storage[slot * 2 + 1] = samples[frame * 2 + 1]
        }
        writePos += frames
    }

    /// Fills `left`/`right`; pads with silence while the buffer is (re)filling and trims drift.
    func pull(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        // Bluetooth outputs pull audio in big, irregular chunks; a small cushion underruns and crackles.
        let prime = Int(sampleRate * cushion)
        let latencyCap = Int(sampleRate * max(0.6, cushion * 3))
        var available = writePos - readPos
        if available > latencyCap { readPos = writePos - prime; available = prime }
        if !primed {
            if available >= prime { primed = true } else {
                for index in 0..<frames { left[index] = 0; right[index] = 0 }
                return
            }
        }
        let count = min(frames, available)
        for index in 0..<count {
            let slot = (readPos + index) % capacity
            left[index] = storage[slot * 2]
            right[index] = storage[slot * 2 + 1]
        }
        for index in count..<frames { left[index] = 0; right[index] = 0 }
        readPos += count
        if count < frames {
            primed = false
            cushion = min(Self.maxCushion, cushion + 0.07)
        }
    }

    /// The last `frames` handed to the speakers, without consuming anything.
    func recent(_ frames: Int) -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        guard primed, readPos >= frames, frames < capacity else { return nil }
        return (readPos - frames..<readPos).map { index in
            let slot = index % capacity
            return (storage[slot * 2] + storage[slot * 2 + 1]) * 0.5
        }
    }

    /// Mono down-mix of everything written since the last drain.
    func drainMono() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let available = writePos - readPos
        guard available > 0 else { return [] }
        var mono = [Float](repeating: 0, count: available)
        for index in 0..<available {
            let slot = (readPos + index) % capacity
            mono[index] = (storage[slot * 2] + storage[slot * 2 + 1]) * 0.5
        }
        readPos = writePos
        return mono
    }
}

/// Isla's own equalizer. It taps one app's audio (the original output is muted while the tap
/// is read), measures its tonal balance, and plays it back through a 3-band EQ. Works the same
/// for Spotify and Apple Music and needs no access to their settings.
/// Karaoke switch shared with the render thread.
final class KaraokeFilter: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false
    private var reducer = VocalReducer()
    private var voice: Float = 0.15
    func set(_ on: Bool, sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        if on && !enabled { reducer = VocalReducer(voice: voice, sampleRate: sampleRate) }
        enabled = on
    }
    func setVoice(_ value: Float) {
        lock.lock(); defer { lock.unlock() }
        voice = value
        reducer.voice = value
    }
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        lock.lock(); defer { lock.unlock() }
        guard enabled else { return }
        reducer.process(left: left, right: right, frames: frames)
    }
}

final class AdaptiveEQEngine: @unchecked Sendable {
    enum Failure: LocalizedError {
        case notRunning, unsupported(String)

        var errorDescription: String? {
            switch self {
            case .notRunning: "Abre la app de música y dale a reproducir."
            case .unsupported(let step):
                "No se pudo procesar el audio (\(step)). Permite a Isla capturar audio en Privacidad y seguridad."
            }
        }
    }

    private static let log = Logger(subsystem: "local.personal.isla", category: "eq")

    /// Called (off the main thread) when the adaptive algorithm picks new gains.
    var onAdapt: (@Sendable (SpectrumBalance.Gains) -> Void)?

    private let stateLock = NSLock()
    private var adaptiveOn = false
    private var bias = SpectrumBalance.Gains(bass: 0, mid: 0, treble: 0)
    private var current = SpectrumBalance.Gains(bass: 0, mid: 0, treble: 0)
    private var preset: [Double]?
    private var analyzer: SpectrumBalance?
    private var firstWindow = true
    private var rate = 48_000.0
    private var karaokeOn = false
    /// How far Isla's own playback runs behind the music app (seconds), 0 when not running.
    var playbackDelay: Double { isRunning ? playRing.currentCushion : 0 }
    func setKaraokeVoice(_ value: Float) { karaoke.setVoice(value) }
    func setKaraoke(_ on: Bool) {
        stateLock.lock(); karaokeOn = on; let sampleRate = rate; stateLock.unlock()
        karaoke.set(on, sampleRate: sampleRate)
    }

    let karaoke = KaraokeFilter()
    private let engine = AVAudioEngine()
    private let eq = AVAudioUnitEQ(numberOfBands: 3 + EqualizerPresets.frequencies.count)
    private var sourceNode: AVAudioSourceNode?
    private let playRing = StereoRing(frames: 1 << 17)
    private let analysisRing = StereoRing(frames: 1 << 17)
    private let analysisQueue = DispatchQueue(label: "isla.eq.analysis", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var configObserver: NSObjectProtocol?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var scratchBuffer: UnsafeMutablePointer<Float>?
    private(set) var isRunning = false
    private var formatListener: AudioObjectPropertyListenerBlock?
    /// Called on the main queue when the captured audio changes sample rate.
    var onFormatChange: (@Sendable () -> Void)?

    init() {
        let bands = eq.bands
        bands[0].filterType = .lowShelf; bands[0].frequency = 140; bands[0].bypass = false
        bands[1].filterType = .parametric; bands[1].frequency = 1_000; bands[1].bandwidth = 2; bands[1].bypass = false
        bands[2].filterType = .highShelf; bands[2].frequency = 5_000; bands[2].bypass = false
        for (index, frequency) in EqualizerPresets.frequencies.enumerated() {
            bands[3 + index].filterType = .parametric
            bands[3 + index].frequency = Float(frequency)
            bands[3 + index].bandwidth = 1
            bands[3 + index].gain = 0
            bands[3 + index].bypass = false
        }
    }

    // MARK: Control

    func configure(adaptive: Bool, bias: SpectrumBalance.Gains) {
        stateLock.lock(); defer { stateLock.unlock() }
        adaptiveOn = adaptive
        self.bias = bias
    }

    func stopAdapting() {
        stateLock.lock(); adaptiveOn = false; stateLock.unlock()
    }

    func setGains(_ gains: SpectrumBalance.Gains) {
        stateLock.lock(); defer { stateLock.unlock() }
        current = gains
        apply(gains)
    }

    /// Ten-band curve on top of flat knobs; nil = none.
    func setPreset(_ bands: [Double]?) {
        stateLock.lock()
        preset = bands?.count == EqualizerPresets.frequencies.count ? bands : nil
        apply(current)
        stateLock.unlock()
    }

    /// New track: re-measure quickly and jump straight to the new correction.
    func resetAnalysis() {
        stateLock.lock(); defer { stateLock.unlock() }
        analyzer = SpectrumBalance(sampleRate: rate)
        firstWindow = true
    }

    /// Call with `stateLock` held, so a late measurement cannot overwrite what the user just chose.
    private func apply(_ gains: SpectrumBalance.Gains) {
        let bands = eq.bands
        bands[0].gain = Float(gains.bass)
        bands[1].gain = Float(gains.mid)
        bands[2].gain = Float(gains.treble)
        // Headroom so boosted bands do not clip.
        let curve = preset
        for index in EqualizerPresets.frequencies.indices { bands[3 + index].gain = Float(curve?[index] ?? 0) }
        eq.globalGain = Float(-0.6 * max(0, gains.bass, gains.mid, gains.treble, curve?.max() ?? 0))
    }

    // MARK: Start / stop

    func start(bundleID: String, initial: SpectrumBalance.Gains) throws {
        stop()
        let processes = Self.audioProcesses(bundleID: bundleID)
        guard !processes.isEmpty else { throw Failure.notRunning }

        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true
        var newTap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &newTap) == noErr else { throw Failure.unsupported("tap") }
        tapID = newTap

        do {
            try startPipeline(description: description, initial: initial)
            isRunning = true
            Self.log.info("EQ engine started for \(bundleID, privacy: .public) (\(processes.count) processes)")
        } catch {
            stop()
            Self.log.error("EQ engine failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    private func startPipeline(description: CATapDescription, initial: SpectrumBalance.Gains) throws {
        var uidRef: Unmanaged<CFString>?
        let outputUID = Self.defaultOutputUID(&uidRef)
        var aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Isla Adaptive EQ",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [["uid": description.uuid.uuidString, "drift": true]],
        ]
        if let outputUID {
            aggregate[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
            aggregate[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outputUID]]
        }
        var newDevice = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newDevice) == noErr else {
            throw Failure.unsupported("dispositivo")
        }
        deviceID = newDevice

        // Only now: joining the output device can change the tap's rate (48 kHz → 44.1 kHz on Bluetooth).
        // Reading it earlier played everything at the wrong speed, with dropouts.
        guard let format = Self.tapFormat(tapID) else { throw Failure.unsupported("formato") }
        // The tap can keep reporting its own rate (48 kHz) while the aggregate actually clocks it at
        // the output's rate (44.1 kHz on Bluetooth). Labelling 44.1 kHz audio as 48 kHz played it ~9 %
        // fast and drained the buffer: a dropout every few seconds. Trust the device clock.
        let sampleRate = Self.effectiveRate(device: Self.nominalRate(deviceID), tap: format.mSampleRate)
        let channels = max(1, Int(format.mChannelsPerFrame))
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0

        stateLock.lock()
        rate = sampleRate
        current = initial
        analyzer = SpectrumBalance(sampleRate: sampleRate)
        firstWindow = true
        apply(initial)
        stateLock.unlock()
        playRing.reset(); analysisRing.reset()

        // Playback graph first (silent until audio arrives), so the original is never muted
        // without something ready to play it.
        guard let playFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw Failure.unsupported("formato de salida")
        }
        let ring = playRing
        let karaoke = karaoke
        karaoke.set(karaokeOn, sampleRate: sampleRate)
        let node = AVAudioSourceNode(format: playFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            ring.pull(frames: Int(frameCount), left: left, right: right, sampleRate: sampleRate)
            karaoke.process(left: left, right: right, frames: Int(frameCount))
            return noErr
        }
        sourceNode = node
        engine.attach(node)
        engine.attach(eq)
        engine.connect(node, to: eq, format: playFormat)
        engine.connect(eq, to: engine.mainMixerNode, format: playFormat)
        do { try engine.start() } catch { throw Failure.unsupported("motor") }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.isRunning else { return }
            try? self.engine.start()
        }

        // Wrong again if the device switches rate later (Bluetooth profile change): ask to be restarted.
        let changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.isRunning, Self.nominalRate(self.deviceID) ?? sampleRate != sampleRate else { return }
            self.onFormatChange?()
        }
        // The tap does not announce its own change; the aggregate device does.
        var changeAddress = Self.sampleRateAddress
        if AudioObjectAddPropertyListenerBlock(deviceID, &changeAddress, .main, changed) == noErr { formatListener = changed }
        Self.log.info("EQ format: \(sampleRate, privacy: .public) Hz, \(channels, privacy: .public) channels")

        let analysis = analysisRing
        // Scratch for mono/surround/planar input, allocated once: the IO block runs on the
        // real-time audio thread (no queue), where allocating can cause dropouts.
        let scratchFrames = 16_384
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames * 2)
        scratchBuffer = scratch
        var newProc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&newProc, deviceID, nil) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            // The tap's streams come after the device's own inputs (a headset microphone, for example).
            let tapStart = buffers.count - (interleaved ? 1 : channels)
            guard tapStart >= 0, buffers.count > tapStart else { return }
            let first = buffers[tapStart]
            guard let data = first.mData else { return }
            let floats = data.assumingMemoryBound(to: Float.self)
            if interleaved {
                let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / channels
                guard frames > 0 else { return }
                if channels == 2 {
                    ring.write(floats, frames: frames)
                    analysis.write(floats, frames: frames)
                } else {
                    // Mono or surround: use the first two channels (duplicate for mono).
                    let count = min(frames, scratchFrames)
                    for frame in 0..<count {
                        scratch[frame * 2] = floats[frame * channels]
                        scratch[frame * 2 + 1] = floats[frame * channels + (channels > 1 ? 1 : 0)]
                    }
                    ring.write(scratch, frames: count)
                    analysis.write(scratch, frames: count)
                }
            } else if let rightData = buffers[channels > 1 ? tapStart + 1 : tapStart].mData {
                let frames = min(scratchFrames, Int(first.mDataByteSize) / MemoryLayout<Float>.size)
                let right = rightData.assumingMemoryBound(to: Float.self)
                for frame in 0..<frames { scratch[frame * 2] = floats[frame]; scratch[frame * 2 + 1] = right[frame] }
                ring.write(scratch, frames: frames)
                analysis.write(scratch, frames: frames)
            }
        }
        guard status == noErr, let newProc else { throw Failure.unsupported("lectura") }
        procID = newProc
        guard AudioDeviceStart(deviceID, newProc) == noErr else { throw Failure.unsupported("inicio") }

        let source = DispatchSource.makeTimerSource(queue: analysisQueue)
        source.schedule(deadline: .now() + 0.5, repeating: 0.25)
        source.setEventHandler { [weak self] in self?.tick() }
        source.resume()
        timer = source
    }

    func stop() {
        timer?.cancel(); timer = nil
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let procID, deviceID != kAudioObjectUnknown {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        procID = nil
        scratchBuffer?.deallocate()
        scratchBuffer = nil
        if let formatListener, deviceID != kAudioObjectUnknown {
            var address = Self.sampleRateAddress
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, .main, formatListener)
        }
        formatListener = nil
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        deviceID = AudioObjectID(kAudioObjectUnknown)
        // Destroying the tap hands the app's own audio straight back.
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        if engine.isRunning { engine.stop() }
        if let sourceNode { engine.detach(sourceNode) }
        sourceNode = nil
        if engine.attachedNodes.contains(eq) { engine.detach(eq) }
        isRunning = false
    }

    /// Levels of what is sounding now, for the turntable's ring. nil when there is no audio to show.
    func visualLevels(_ bands: SpectrumBands) -> [Float]? {
        guard isRunning, let samples = playRing.recent(SpectrumBands.frames) else { return nil }
        stateLock.lock(); let sampleRate = rate; stateLock.unlock()
        return bands.levels(samples, sampleRate: sampleRate)
    }

    // MARK: Adaptive loop

    private func tick() {
        let mono = analysisRing.drainMono()
        guard !mono.isEmpty else { return }
        stateLock.lock()
        guard adaptiveOn, let analyzer else { stateLock.unlock(); return }
        analyzer.feed(mono)
        let needed = firstWindow ? 3.0 : 8.0
        guard analyzer.analysedSeconds >= needed, let result = analyzer.result() else { stateLock.unlock(); return }
        let target = SpectrumBalance.gains(for: result, outputBias: bias)
        var next = target
        if !firstWindow {
            func blend(_ old: Double, _ new: Double) -> Double { (old * 0.5 + new * 0.5).rounded() }
            next = .init(bass: blend(current.bass, target.bass), mid: blend(current.mid, target.mid),
                         treble: blend(current.treble, target.treble))
        }
        firstWindow = false
        current = next
        self.analyzer = SpectrumBalance(sampleRate: rate)
        apply(next)
        stateLock.unlock()
        onAdapt?(next)
    }

    // MARK: Core Audio helpers

    static func effectiveRate(device: Double?, tap: Double) -> Double {
        if let device, device.isFinite, device >= 8_000 { return device }
        return tap
    }

    private static func nominalRate(_ device: AudioObjectID) -> Double? {
        guard device != kAudioObjectUnknown else { return nil }
        var address = sampleRateAddress
        var value = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, value > 0 else { return nil }
        return value
    }

    private static let sampleRateAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyNominalSampleRate,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    private static let tapFormatAddress = AudioObjectPropertyAddress(
        mSelector: kAudioTapPropertyFormat,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    private static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = tapFormatAddress
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr, format.mSampleRate > 0 else { return nil }
        return format
    }

    /// Audio-HAL process objects belonging to the app (main process and helpers).
    private static func audioProcesses(bundleID: String) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects.filter { object in
            var bundleAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var ref: Unmanaged<CFString>?
            var refSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(object, &bundleAddress, 0, nil, &refSize, &ref) == noErr,
                  let id = ref?.takeRetainedValue() as String? else { return false }
            return id == bundleID || id.hasPrefix(bundleID + ".")
        }
    }

    private static func defaultOutputUID(_ ref: inout Unmanaged<CFString>?) -> String? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        var uidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &uidAddress, 0, nil, &uidSize, &ref) == noErr else { return nil }
        return ref?.takeRetainedValue() as String?
    }
}
