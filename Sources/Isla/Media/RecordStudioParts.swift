import SwiftUI
import IslandCore

// Botones, progreso y visualizador del tocadiscos.

extension RecordPlayerPalette {
    /// Raised surface of the studio panels, between the background and the metal.
    var panel: Color {
        Color(nsColor: background.blended(withFraction: 0.13, of: NSColor(metal)) ?? background)
    }
    var raised: Color {
        Color(nsColor: background.blended(withFraction: 0.24, of: NSColor(metal)) ?? background)
    }
    /// Stands in for a cover: the palette's colour, a little different on each disc.
    func placeholder(_ seed: Int) -> Color {
        let base = NSColor(accent).usingColorSpace(.deviceRGB) ?? .gray
        let shift = CGFloat((seed % 5 + 5) % 5) * 0.09
        return Color(nsColor: base.blended(withFraction: 0.35 + shift, of: background) ?? base)
    }
}

struct StudioButtonStyle: ButtonStyle {
    let palette: RecordPlayerPalette
    var active = false
    var size: CGFloat = 38
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(active ? Color(nsColor: palette.background) : palette.ink)
            .padding(.horizontal, 4)
            .frame(minWidth: size, minHeight: size)
            .background(active ? palette.accent : palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .contentShape(Capsule())
    }
}

/// Full-width progress you can drag; the music jumps when you let go.
struct StudioSeekBar: View {
    let progress: Double
    let palette: RecordPlayerPalette
    let seek: (Double) -> Void
    @State private var drag: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { proxy in
            let value = drag ?? progress
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(palette.raised).frame(height: 5)
                Capsule().fill(palette.accent).frame(width: max(5, width * value), height: 5)
                Circle().fill(palette.ink)
                    .frame(width: 13, height: 13)
                    .offset(x: min(width - 13, max(0, width * value - 6.5)))
                    .opacity(hovering || drag != nil ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag = min(1, max(0, $0.location.x / max(1, width))) }
                .onEnded { value in
                    let target = min(1, max(0, value.location.x / max(1, width)))
                    drag = nil
                    seek(target)
                })
        }
        .frame(height: 20)
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel("Posición de la canción")
        .accessibilityValue("\(Int(progress * 100)) por ciento")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(1, progress + 0.05))
            case .decrement: seek(max(0, progress - 0.05))
            @unknown default: break
            }
        }
    }
}

/// Ring of bars that follows the sound actually being played.
struct RecordSpectrumRing: View {
    let diameter: CGFloat
    let accent: Color
    /// Reduce Motion: drawn once, not animated.
    var still = false
    let levels: (Date) -> [Float]
    @State private var smoother = Smoother()

    nonisolated static let bars = 96

    final class Smoother {
        var values = [Float](repeating: 0, count: RecordSpectrumRing.bars / 2)
        func step(_ target: [Float]) {
            for index in values.indices where index < target.count {
                let rate: Float = target[index] > values[index] ? 0.6 : 0.16
                values[index] += (target[index] - values[index]) * rate
            }
        }
    }

    /// A made-up spectrum for when the audio is not going through Isla.
    nonisolated static func idleLevels(at time: Double) -> [Float] {
        let time = time.isFinite ? time : 0
        let beat = pow(1 - (time * 1.9 - (time * 1.9).rounded(.down)), 2)
        return (0..<bars / 2).map { index in
            let band = Double(index), high = band / Double(bars / 2 - 1)
            let value = 0.28 + 0.32 * beat * (1 - high) + 0.18 * sin(time * 3.1 + band * 0.9)
                + 0.14 * sin(time * 5.3 - band * 1.7) + 0.08 * sin(time * 8.7 + band * 0.37)
            return Float(min(1, max(0.03, value)))
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
            Canvas { canvas, size in
                let target = levels(context.date)
                if still { smoother.values = target } else { smoother.step(target) }
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let inner = diameter * 0.514
                for bar in 0..<Self.bars {
                    // Mirrored left and right, with the bass at the bottom.
                    let half = Self.bars / 2
                    let index = bar < half ? bar : Self.bars - 1 - bar
                    let value = CGFloat(smoother.values[index])
                    let angle = .pi / 2 - (Double(bar) + 0.5) * 2 * .pi / Double(Self.bars)
                    let outer = inner + diameter * (0.006 + 0.085 * value)
                    var path = Path()
                    path.move(to: CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
                    path.addLine(to: CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer))
                    canvas.stroke(path, with: .color(accent.opacity(0.3 + 0.7 * Double(value))),
                                  style: StrokeStyle(lineWidth: max(2, diameter * 0.0075), lineCap: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Heart for the current Apple Music song.
struct StudioFavoriteButton: View {
    let palette: RecordPlayerPalette
    let trackID: String
    @State private var favorite: Bool?
    @State private var busy = false
    @State private var failed: String?

    var body: some View {
        Button {
            let target = !(favorite ?? false)
            busy = true
            Task {
                defer { busy = false }
                do { favorite = try await MusicFavorite.shared.set(target, trackID: trackID); failed = nil }
                catch { failed = error.localizedDescription }
            }
        } label: {
            Image(systemName: favorite == true ? "heart.fill" : "heart")
        }
        .buttonStyle(StudioButtonStyle(palette: palette, active: favorite == true))
        .disabled(busy || favorite == nil)
        .accessibilityLabel(favorite == true ? "Quitar de favoritas" : "Marcar como favorita")
        .help(failed ?? (favorite == true ? "Quitar de favoritas" : "Marcar como favorita"))
        .task(id: trackID) {
            favorite = nil
            favorite = try? await MusicFavorite.shared.read(trackID: trackID)
        }
    }
}

actor MusicFavorite {
    static let shared = MusicFavorite()
    private let bridge = AppleMusicBridge()

    func read(trackID: String) async throws -> Bool { try await ask("favorite", trackID) }
    func set(_ value: Bool, trackID: String) async throws -> Bool { try await ask(value ? "favoriteOn" : "favoriteOff", trackID) }

    /// The song is named, so a change of track in between cannot mark the wrong one.
    private func ask(_ operation: String, _ trackID: String) async throws -> Bool {
        guard let value = try await bridge.query(operation, argument: trackID).favorite else {
            throw MusicFailure(message: "Música no permite marcar esta canción.")
        }
        return value
    }
}
