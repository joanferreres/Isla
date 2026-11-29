import SwiftUI
import WidgetKit
import AppKit
import Darwin

struct RecordEntry: TimelineEntry {
    var date = Date()
    var title: String?
    var artist: String?
    var artwork: Data?
    var playing = false
    var startedAt = Date()
    var position = 0.0
    var duration = 0.0
    var source = ""
    var background: UInt32 = 0x0B1017
    var accent: UInt32 = 0x7AB0FF
    var ink: UInt32 = 0xEBF2FF

    /// Playing and not past its end: the app may have been closed since it was written.
    var live: Bool { playing && duration > 0 && startedAt.addingTimeInterval(duration) > date }
}

struct RecordProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecordEntry {
        RecordEntry(title: "Tocadiscos", artist: "Apple Music o Spotify", playing: true, startedAt: Date().addingTimeInterval(-70),
                    position: 70, duration: 220, source: "Apple Music")
    }

    func getSnapshot(in context: Context, completion: @escaping (RecordEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecordEntry>) -> Void) {
        let entry = current()
        var entries = [entry]
        if entry.live {
            // When the song ends without news from the app, stop pretending it plays.
            var ended = entry
            ended.date = entry.startedAt.addingTimeInterval(entry.duration + 1)
            entries.append(ended)
        }
        completion(Timeline(entries: entries, policy: .after(Date().addingTimeInterval(900))))
    }

    private func current() -> RecordEntry {
        guard let user = getpwuid(getuid()) else { return RecordEntry() }
        let url = URL(fileURLWithPath: String(cString: user.pointee.pw_dir))
            .appendingPathComponent("Library/Application Support/Isla/Widget/record.json")
        guard let data = try? Data(contentsOf: url),
              let track = try? JSONDecoder().decode(WidgetTrack.self, from: data) else { return RecordEntry() }
        var entry = RecordEntry(title: track.title, artist: track.artist, artwork: track.artwork, playing: track.playing ?? false)
        entry.startedAt = track.startedAt ?? Date()
        entry.position = track.position ?? 0
        entry.duration = track.duration ?? 0
        entry.source = track.source ?? ""
        entry.background = track.background ?? entry.background
        entry.accent = track.accent ?? entry.accent
        entry.ink = track.ink ?? entry.ink
        return entry
    }

    private struct WidgetTrack: Decodable {
        let title: String
        let artist: String
        let artwork: Data?
        let playing: Bool?
        let startedAt: Date?
        let position: Double?
        let duration: Double?
        let source: String?
        let background: UInt32?
        let accent: UInt32?
        let ink: UInt32?
    }
}

private func color(_ rgb: UInt32) -> Color {
    Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
}

struct RecordWidgetView: View {
    let entry: RecordEntry
    @Environment(\.widgetFamily) private var environmentFamily
    var previewFamily: WidgetFamily?

    private var family: WidgetFamily { previewFamily ?? environmentFamily }
    private var accent: Color { color(entry.accent) }
    private var ink: Color { color(entry.ink) }

    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            default: medium
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) { backdrop }
        .environment(\.colorScheme, .dark)
        .widgetURL(URL(string: "isla://tocadiscos"))
    }

    private var backdrop: some View {
        ZStack {
            color(entry.background)
            LinearGradient(colors: [accent.opacity(0.22), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Disc(entry: entry).frame(width: 82, height: 82)
                Spacer(minLength: 0)
                status
            }
            Spacer(minLength: 0)
            titles(.subheadline)
            if entry.title != nil { progress(clock: false) }
        }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            Disc(entry: entry).frame(width: 118, height: 118)
            VStack(alignment: .leading, spacing: 8) {
                HStack { sourceLabel; Spacer(minLength: 0); status }
                titles(.headline)
                Spacer(minLength: 0)
                if entry.title != nil { progress(clock: true); controls(size: 30) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var large: some View {
        VStack(spacing: 12) {
            HStack { sourceLabel; Spacer(); status }
            Disc(entry: entry).frame(width: 178, height: 178).frame(maxHeight: .infinity)
            titles(.title3).frame(maxWidth: .infinity, alignment: .leading)
            if entry.title != nil { progress(clock: true); controls(size: 38) }
        }
    }

    private func titles(_ font: Font) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.title ?? "Tocadiscos").font(font.weight(.semibold)).foregroundStyle(ink).lineLimit(1)
            Text(entry.artist ?? "Pon música y ábrelo").font(.caption).foregroundStyle(ink.opacity(0.65)).lineLimit(1)
        }
    }

    private var sourceLabel: some View {
        Text(entry.source).font(.caption2.weight(.medium)).foregroundStyle(accent).lineLimit(1)
    }

    private var status: some View {
        Image(systemName: entry.live ? "waveform" : entry.title == nil ? "music.note" : "pause.fill")
            .font(.caption.weight(.semibold)).foregroundStyle(accent)
            .accessibilityLabel(entry.live ? "Sonando" : "En pausa")
    }

    @ViewBuilder private func progress(clock: Bool) -> some View {
        if entry.duration > 0 {
            if entry.live {
                let range = entry.startedAt...entry.startedAt.addingTimeInterval(entry.duration)
                VStack(spacing: 2) {
                    ProgressView(timerInterval: range, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                        .progressViewStyle(.linear).tint(accent)
                    if clock {
                        HStack {
                            Text(timerInterval: range, countsDown: false)
                            Spacer()
                            Text(time(entry.duration)).multilineTextAlignment(.trailing)
                        }
                        .font(.caption2.monospacedDigit()).foregroundStyle(ink.opacity(0.6))
                    }
                }
            } else {
                ProgressView(value: min(entry.duration, max(0, entry.position)), total: entry.duration)
                    .progressViewStyle(.linear).tint(accent.opacity(0.6))
            }
        }
    }

    private func controls(size: CGFloat) -> some View {
        HStack(spacing: 10) {
            control("backward.fill", "anterior", "Canción anterior", size)
            control(entry.live ? "pause.fill" : "play.fill", "pausa", entry.live ? "Pausar" : "Reproducir", size, main: true)
            control("forward.fill", "siguiente", "Siguiente canción", size)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func control(_ symbol: String, _ action: String, _ label: String, _ size: CGFloat, main: Bool = false) -> some View {
        Link(destination: URL(string: "isla://musica/\(action)")!) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(main ? color(entry.background) : ink)
                .frame(width: main ? size * 1.5 : size, height: size)
                .background(main ? accent : ink.opacity(0.14), in: Capsule())
        }
        .accessibilityLabel(label)
    }

    private func time(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct Disc: View {
    let entry: RecordEntry

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            vinyl(side * 0.88)
                .frame(width: side, height: side, alignment: .leading)
                .overlay { tonearm }
        }
        .accessibilityHidden(true)
    }

    private func vinyl(_ side: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(white: 0.05))
            ForEach(0..<7) { ring in
                Circle().strokeBorder(.white.opacity(ring.isMultiple(of: 3) ? 0.16 : 0.07), lineWidth: 0.8)
                    .padding(side * (0.02 + 0.03 * CGFloat(ring)))
            }
            Circle().fill(AngularGradient(colors: [.white.opacity(0.14), .clear, .clear, .white.opacity(0.1), .clear, .clear, .white.opacity(0.14)], center: .center))
            Group {
                if let data = entry.artwork, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        color(entry.accent)
                        Image(systemName: "music.note").font(.system(size: side * 0.16, weight: .semibold)).foregroundStyle(color(entry.background))
                    }
                }
            }
            .frame(width: side * 0.5, height: side * 0.5)
            .clipShape(Circle())
            Circle().fill(.black).frame(width: side * 0.045, height: side * 0.045)
        }
        .frame(width: side, height: side)
    }

    private var tonearm: some View {
        Canvas { context, size in
            let playing = entry.live
            let pivot = CGPoint(x: size.width * 0.92, y: size.height * 0.14)
            let elbow = CGPoint(x: size.width * (playing ? 0.86 : 0.97), y: size.height * 0.55)
            let needle = CGPoint(x: size.width * (playing ? 0.70 : 0.95), y: size.height * 0.74)
            let arm = Path { $0.move(to: pivot); $0.addLine(to: elbow); $0.addLine(to: needle) }
            context.stroke(arm, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: size.width * 0.045, lineCap: .round, lineJoin: .round))
            context.stroke(arm, with: .color(color(entry.ink).opacity(0.85)), style: StrokeStyle(lineWidth: size.width * 0.022, lineCap: .round, lineJoin: .round))
            let base = Path(ellipseIn: CGRect(x: pivot.x - size.width * 0.06, y: pivot.y - size.width * 0.06, width: size.width * 0.12, height: size.width * 0.12))
            context.fill(base, with: .color(Color(white: 0.14)))
            context.stroke(base, with: .color(color(entry.ink).opacity(0.7)), lineWidth: 1)
            let head = Path(ellipseIn: CGRect(x: needle.x - size.width * 0.03, y: needle.y - size.width * 0.03, width: size.width * 0.06, height: size.width * 0.06))
            context.fill(head, with: .color(color(entry.accent)))
        }
    }
}

#if !PREVIEW
@main struct IslaRecordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "IslaRecord", provider: RecordProvider()) { entry in
            RecordWidgetView(entry: entry)
        }
        .configurationDisplayName("Tocadiscos")
        .description("La canción que suena, su progreso y los controles, con los colores del tocadiscos.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
#endif
