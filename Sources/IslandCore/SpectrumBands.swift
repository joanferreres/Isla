import Accelerate
import Foundation

/// Turns the latest samples into a few log-spaced levels (0…1) for drawing.
public final class SpectrumBands {
    public static let frames = 2048
    private let count: Int
    private let fft: FFTSetup?
    private let window: [Float]

    public init(count: Int) {
        self.count = count
        fft = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
        var hann = [Float](repeating: 0, count: Self.frames)
        vDSP_hann_window(&hann, vDSP_Length(Self.frames), Int32(vDSP_HANN_NORM))
        window = hann
    }

    deinit { if let fft { vDSP_destroy_fftsetup(fft) } }

    public func levels(_ samples: [Float], sampleRate: Double) -> [Float] {
        guard let fft, samples.count >= Self.frames, sampleRate > 0 else { return [Float](repeating: 0, count: count) }
        let half = Self.frames / 2
        var windowed = [Float](repeating: 0, count: Self.frames)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(Self.frames))
        var real = [Float](repeating: 0, count: half), imag = real, power = real
        real.withUnsafeMutableBufferPointer { realPart in
            imag.withUnsafeMutableBufferPointer { imagPart in
                var split = DSPSplitComplex(realp: realPart.baseAddress!, imagp: imagPart.baseAddress!)
                windowed.withUnsafeBufferPointer {
                    $0.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, 11, FFTDirection(kFFTDirection_Forward))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        let bin = sampleRate / Double(Self.frames)
        let low = 50.0, high = min(12_000, sampleRate * 0.45)
        return (0..<count).map { band in
            let from = low * pow(high / low, Double(band) / Double(count))
            let to = low * pow(high / low, Double(band + 1) / Double(count))
            let first = min(half - 1, max(1, Int(from / bin)))
            let last = min(half - 1, max(first, Int(to / bin)))
            let peak = power[first...last].max() ?? 0
            // Music falls off with frequency: lift the highs so the whole ring moves.
            let tilt = 14 * Double(band) / Double(max(1, count - 1))
            let full = Double(Self.frames * Self.frames)
            let decibels = 10 * log10(Double(peak) / full + 1e-12) + tilt
            return Float(min(1, max(0, (decibels + 58) / 52)))
        }
    }
}
