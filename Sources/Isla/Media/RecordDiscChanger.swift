import SwiftUI
import IslandCore

/// Half-clipped rotary disc selector — discs stay **flat / facing the camera**.
/// Rest: compact arc. Hover: wider fan (scale/spacing only, no 3D yaw). Click to play.
struct RecordDiscChanger: View {
    let palette: RecordPlayerPalette
    let reduceMotion: Bool
    let diameter: CGFloat
    let currentTitle: String?
    let currentArtist: String?
    var studio = false
    /// Cover already on the platter, for the song that is playing.
    var currentArtwork: NSImage?
    /// Studio labels may reach this far from the window's left edge.
    var labelLimit: CGFloat = 0
    /// Shown open from the start (tests).
    var startsOpen = false
    /// Replaces the playlist lookup in tests.
    var loadCatalog: (() async throws -> MusicPlaylistCatalog)?
    let onPlay: (MusicCassetteTrack, NSImage?, Data?) async -> String?

    @State private var service = MusicPlaylistService()
    @State private var catalog: MusicPlaylistCatalog?
    @State private var error: String?
    @State private var loading = true
    /// Continuous cursor in playlist-index space. Integer = snapped front track.
    @State private var cursor = 0.0
    @State private var artworks: [String: NSImage] = [:]
    /// Raw bytes kept so the main platter can prime Music's cover cache on click.
    @State private var artworkData: [String: Data] = [:]
    @State private var busy = false
    @State private var status: String?
    @State private var turning = false
    @State private var turnOrigin = 0.0
    @State private var samples: [(Date, Double)] = []
    @State private var dragLastAngle: Double?
    @State private var snapTask: Task<Void, Never>?
    @State private var prefetchTask: Task<Void, Never>?
    /// 0 = stacked rest, 1 = fully fanned (hover / turning).
    @State private var fan: CGFloat = 0

    @State private var hovering = false

    private let sideSlots = 4

    private var tracks: [MusicCassetteTrack] { catalog?.tracks ?? [] }

    /// Rest vs hover: spacing and orbit only — discs never tip edge-on.
    private var slotSpacing: Double { Double(studio ? 17 + 24 * fan : 24 + 28 * fan) } // 24° → 52°
    private var radius: CGFloat { diameter * (studio ? 0.2 + 0.1 * fan : 0.32 + 0.12 * fan) } // 0.32 → 0.44
    private var discSize: CGFloat { diameter * (studio ? 0.21 : 0.24) }
    /// Studio: the whole tray grows from a small closed stack to the open carousel.
    private var trayScale: CGFloat { studio ? 0.6 + 0.4 * fan : 1 }
    /// How far the tray reaches from the window's edge.
    private var reach: CGFloat { studio ? diameter * (0.215 + 0.275 * fan) : diameter * 0.5 }

    private var frontIndex: Int {
        guard !tracks.isEmpty else { return 0 }
        let count = tracks.count
        let moved = Int(cursor.rounded())
        return ((moved % count) + count) % count
    }

    private var frontTrack: MusicCassetteTrack? {
        guard tracks.indices.contains(frontIndex) else { return nil }
        return tracks[frontIndex]
    }

    var body: some View {
        ZStack {
            if studio { tray } else { ringWell }
            if loading {
                ProgressView().controlSize(.small)
                    .offset(x: diameter * 0.22)
            } else if tracks.isEmpty {
                Text(error ?? "Sin discos en la playlist")
                    .font(.caption2)
                    .foregroundStyle(palette.ink.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .frame(width: diameter * 0.4)
                    .offset(x: studio ? reach + 14 + diameter * 0.2 : diameter * 0.22)
            } else {
                carousel.scaleEffect(trayScale)
                if studio { studioLabels } else { selectionTitle }
                if busy {
                    ProgressView().controlSize(.small)
                        .offset(x: diameter * 0.22)
                }
            }
            if let status {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
                    .lineLimit(2)
                    .frame(width: diameter * 0.42)
                    .offset(x: diameter * 0.52, y: diameter * 0.28)
            }
        }
        .frame(width: diameter, height: diameter)
        .background {
            ChangerTurnSurface(
                reach: reach,
                onTorque: { degrees in applyTorque(degrees) },
                onFinish: { cancelled in scheduleSnap(cancelled: cancelled) },
                watchesPointer: fan > 0 && !startsOpen,
                onPointerLeft: pointerLeft
            )
            .frame(width: diameter, height: diameter)
            .allowsHitTesting(false)
        }
        .gesture(angularDrag)
        .contentShape(Path(CGRect(x: diameter * 0.5, y: 0, width: reach, height: diameter)))
        .onHover { inside in
            hovering = inside
            setFan(inside || turning ? 1 : 0)
        }
        .help(frontTrack.map { "\($0.title) — pasa el cursor para abrir el abanico; clic para reproducir" } ?? "Cambiador de discos")
        .onAppear { if startsOpen { fan = 1 } }
        .task(id: "\(currentTitle ?? "")|\(currentArtist ?? "")") { await reload() }
        .onDisappear {
            snapTask?.cancel()
            prefetchTask?.cancel()
            RecordGestureClaim.selectorActive = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cambiador de discos")
        .accessibilityValue(frontTrack.map(\.title) ?? "")
        .accessibilityHint("Pasa el cursor para desplegar; haz clic en un disco para reproducirlo")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: nudgeSlots(1)
            case .decrement: nudgeSlots(-1)
            @unknown default: break
            }
        }
        .accessibilityAction(.default) {
            if let frontTrack { play(frontTrack) }
        }
    }

    private var ringWell: some View {
        ZStack {
            Circle()
                .strokeBorder(palette.metal.opacity(studio ? 0.2 * fan : 0.12 + 0.2 * fan), lineWidth: 1.2)
            // Soft well shadow so the fan reads against the panel.
            Circle()
                .fill(
                    RadialGradient(
                        colors: [.black.opacity(0.35 * fan), .clear],
                        center: .center,
                        startRadius: diameter * 0.08,
                        endRadius: diameter * 0.48
                    )
                )
        }
        .frame(width: diameter * 0.94, height: diameter * 0.94)
        .allowsHitTesting(false)
    }

    private var carousel: some View {
        let count = tracks.count
        let spacing = slotSpacing
        let orbit = radius
        let size = discSize
        return ZStack {
            ForEach(visibleEntries(count: count), id: \.index) { entry in
                let degrees = entry.delta * spacing
                let theta = degrees * .pi / 180
                let depth = cos(theta)
                let atFront = abs(entry.delta) < 0.45
                // Flat to camera — only mild scale/opacity for depth, never rotation3D yaw.
                let scale = atFront ? (studio ? 1.12 + 0.28 * fan : 1.06) : studio ? 0.88 : max(0.82, 0.9 + 0.1 * depth)
                Button {
                    play(entry.track, selecting: entry.index)
                } label: {
                    ChangerDisc(
                        artwork: cover(entry.track),
                        palette: palette,
                        emphasized: atFront,
                        placeholder: studio ? palette.placeholder(entry.index) : nil
                    )
                    .frame(width: size, height: size)
                    .scaleEffect(scale)
                    .brightness(studio ? -0.28 * (1 - max(0, depth)) : 0)
                    .opacity(studio ? 1 : 0.4 + 0.6 * max(0.2, depth))
                    .shadow(
                        color: .black.opacity(atFront ? 0.45 : 0.2),
                        radius: atFront ? 8 : 3,
                        y: atFront ? 4 : 2
                    )
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .offset(x: orbit * cos(theta), y: orbit * sin(theta))
                .zIndex(100 + depth * 40 - abs(entry.delta))
                .accessibilityLabel(entry.track.title)
                .accessibilityHint("Reproduce en el tocadiscos")
            }
        }
        .frame(width: diameter, height: diameter)
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: fan)
    }

    private var selectionTitle: some View {
        Group {
            if let frontTrack, !loading {
                let angle = -60.0 * .pi / 180
                let orbit = diameter * 0.52
                let furtherRight = diameter * 0.18
                VStack(alignment: .leading, spacing: 2) {
                    Text(frontTrack.title)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(2)
                    if !frontTrack.artist.isEmpty {
                        Text(frontTrack.artist)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .compositingGroup()
                .blendMode(.difference)
                .frame(width: max(100, diameter * 0.42), alignment: .leading)
                .offset(
                    x: orbit * CGFloat(cos(angle)) + furtherRight,
                    y: orbit * CGFloat(sin(angle))
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func isCurrent(_ track: MusicCassetteTrack) -> Bool {
        track.title == currentTitle && (currentArtist == nil || currentArtist == track.artist)
    }

    private func cover(_ track: MusicCassetteTrack) -> NSImage? {
        artworks[track.id] ?? (studio && isCurrent(track) ? currentArtwork : nil)
    }

    /// The round tray the discs come out of; half of it is past the window's edge.
    private var tray: some View {
        Circle()
            .fill(palette.panel)
            .overlay(Circle().strokeBorder(palette.ink.opacity(0.08), lineWidth: 1))
            .frame(width: reach * 2, height: reach * 2)
            .shadow(color: .black.opacity(0.35 * fan), radius: 18, x: 6)
            .allowsHitTesting(false)
    }

    /// Closed: the disc in front. Open: also what follows and where you are in the playlist.
    private var studioLabels: some View {
        let start = reach + 16
        let width = min(200, labelLimit - start)
        return Group {
            if let frontTrack, width > 70 {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isCurrent(frontTrack) ? "Sonando" : "Pulsa para ponerla")
                        .font(.caption.weight(.medium)).foregroundStyle(palette.accent)
                    Text(frontTrack.title).font(.callout.weight(.semibold)).lineLimit(2)
                    if !frontTrack.artist.isEmpty {
                        Text(frontTrack.artist).font(.caption).foregroundStyle(palette.ink.opacity(0.65)).lineLimit(1)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if tracks.count > 1 {
                            Text("Después: \(tracks[(frontIndex + 1) % tracks.count].title)").lineLimit(1)
                        }
                        Text("\(catalog?.name ?? "") · \(frontIndex + 1) de \(tracks.count)").monospacedDigit().lineLimit(1)
                    }
                    .font(.caption2).foregroundStyle(palette.ink.opacity(0.6)).padding(.top, 5)
                    .opacity(Double(fan))
                }
                .foregroundStyle(palette.ink)
                .frame(width: width, alignment: .leading)
                .offset(x: start + width / 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func setFan(_ target: CGFloat) {
        let value = min(1, max(0, target))
        guard abs(fan - value) > 0.01 else { return }
        withAnimation(reduceMotion ? nil : .interpolatingSpring(stiffness: 220, damping: 22)) {
            fan = value
        }
    }

    private func play(_ track: MusicCassetteTrack, selecting index: Int? = nil) {
        setFan(1)
        if let index {
            snapTask?.cancel()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                cursor = Double(index)
            }
        } else {
            commitFrontSelection(animated: false)
        }
        Task {
            busy = true
            status = nil
            defer { busy = false }
            if let message = await onPlay(track, artworks[track.id], artworkData[track.id]) {
                status = message
            }
        }
    }

    private struct VisibleEntry {
        let index: Int
        let delta: Double
        let track: MusicCassetteTrack
    }

    private func visibleEntries(count: Int) -> [VisibleEntry] {
        guard count > 0 else { return [] }
        var entries: [VisibleEntry] = []
        var seen = Set<Int>()
        let span = min(sideSlots, max(count / 2, 0))
        for step in -span...span {
            let index = ((Int(cursor.rounded()) + step) % count + count) % count
            guard seen.insert(index).inserted else { continue }
            let delta = shortestIndexDelta(Double(index) - cursor, count: count)
            guard abs(delta) <= Double(sideSlots) + 0.6 else { continue }
            entries.append(VisibleEntry(index: index, delta: delta, track: tracks[index]))
        }
        if entries.count < min(count, sideSlots * 2 + 1) {
            for index in 0..<count where !seen.contains(index) {
                let delta = shortestIndexDelta(Double(index) - cursor, count: count)
                if abs(delta) <= Double(sideSlots) + 0.6 {
                    seen.insert(index)
                    entries.append(VisibleEntry(index: index, delta: delta, track: tracks[index]))
                }
            }
        }
        return entries
    }

    private func shortestIndexDelta(_ raw: Double, count: Int) -> Double {
        guard count > 0 else { return 0 }
        var d = raw.truncatingRemainder(dividingBy: Double(count))
        if d > Double(count) / 2 { d -= Double(count) }
        if d <= -Double(count) / 2 { d += Double(count) }
        return d
    }

    private var angularDrag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard value.location.x >= diameter * 0.5 else { return }
                let center = CGPoint(x: diameter / 2, y: diameter / 2)
                let angle = atan2(value.location.y - center.y, value.location.x - center.x) * 180 / .pi
                if dragLastAngle == nil {
                    beginTurn()
                    dragLastAngle = angle
                    return
                }
                var delta = angle - (dragLastAngle ?? angle)
                if delta > 180 { delta -= 360 }
                if delta < -180 { delta += 360 }
                dragLastAngle = angle
                applyTorque(delta)
            }
            .onEnded { _ in
                dragLastAngle = nil
                scheduleSnap(cancelled: false)
            }
    }

    private func beginTurn() {
        snapTask?.cancel()
        snapTask = nil
        setFan(1)
        if !turning {
            turning = true
            RecordGestureClaim.selectorActive = true
            turnOrigin = cursor
            samples = [(Date(), cursor)]
        }
    }

    private func applyTorque(_ degrees: Double) {
        guard degrees.isFinite, degrees != 0, !tracks.isEmpty else { return }
        beginTurn()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            cursor += degrees / max(slotSpacing, 1)
        }
        samples.append((Date(), cursor))
        if samples.count > 12 { samples.removeFirst(samples.count - 12) }
    }

    private func scheduleSnap(cancelled: Bool) {
        snapTask?.cancel()
        if cancelled {
            snapTask = nil
            cancelTurn()
            return
        }
        snapTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            commitFrontSelection(animated: true)
        }
    }

    private func pointerLeft() {
        guard fan > 0 else { return }
        hovering = false
        dragLastAngle = nil
        if turning { commitFrontSelection(animated: true) }
        setFan(0)
    }

    private func cancelTurn() {
        turning = false
        RecordGestureClaim.selectorActive = false
        samples = []
        dragLastAngle = nil
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            cursor = turnOrigin
        }
        setFan(0)
    }

    private func commitFrontSelection(animated: Bool) {
        guard !tracks.isEmpty else {
            turning = false
            RecordGestureClaim.selectorActive = false
            return
        }
        var position = cursor
        let velocity = angularVelocity()
        if animated, !reduceMotion, abs(velocity) > 2 {
            position += velocity * 0.14
        }
        let count = tracks.count
        let next = ((Int(position.rounded()) % count) + count) % count
        let animation = (animated && !reduceMotion)
            ? Animation.interpolatingSpring(stiffness: 240, damping: 24)
            : nil
        withAnimation(animation) {
            cursor = Double(next)
        }
        turning = false
        RecordGestureClaim.selectorActive = false
        samples = []
        dragLastAngle = nil
        // Turned and let go outside: close the tray.
        if !hovering { setFan(0) }
    }

    private func angularVelocity() -> Double {
        guard samples.count >= 2, let first = samples.first, let last = samples.last else { return 0 }
        let dt = last.0.timeIntervalSince(first.0)
        guard dt > 0.02 else { return 0 }
        return (last.1 - first.1) / dt
    }

    private func reload() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let catalog = if let loadCatalog { try await loadCatalog() } else { try await service.changerCatalog() }
            self.catalog = catalog
            let count = catalog.tracks.count
            if let match = catalog.tracks.firstIndex(where: {
                $0.title == currentTitle && (currentArtist == nil || currentArtist == $0.artist)
            }) {
                cursor = Double(match)
            } else {
                let current = Int(cursor.rounded())
                if count == 0 {
                    cursor = 0
                } else if current < 0 || current >= count {
                    cursor = 0
                } else {
                    cursor = Double(current)
                }
            }
            turning = false
            RecordGestureClaim.selectorActive = false
            // Eagerly warm every cover so the fan never shows blank vinyl.
            prefetchAllCovers()
        } catch {
            catalog = nil
            self.error = error.localizedDescription
        }
    }

    private func nudgeSlots(_ delta: Int) {
        guard !tracks.isEmpty, delta != 0 else { return }
        snapTask?.cancel()
        setFan(1)
        let count = tracks.count
        let next = ((Int(cursor.rounded()) + delta) % count + count) % count
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
            cursor = Double(next)
        }
    }

    /// Fetch artwork for the entire changer catalog (bounded concurrency).
    private func prefetchAllCovers() {
        prefetchTask?.cancel()
        let pending = tracks.filter { artworks[$0.id] == nil }
        guard !pending.isEmpty else { return }
        let service = service
        prefetchTask = Task { @MainActor in
            await withTaskGroup(of: (String, Data?, NSImage?).self) { group in
                var iterator = pending.makeIterator()
                let workers = min(6, pending.count)
                for _ in 0..<workers {
                    guard let track = iterator.next() else { break }
                    let trackID = track.id
                    group.addTask {
                        let data = try? await service.artwork(trackID: trackID)
                        return (trackID, data, data.flatMap(NSImage.init(data:)))
                    }
                }
                while let (id, data, image) = await group.next() {
                    if Task.isCancelled { break }
                    if let data { artworkData[id] = data }
                    if let image { artworks[id] = image }
                    if let track = iterator.next() {
                        let trackID = track.id
                        group.addTask {
                            let data = try? await service.artwork(trackID: trackID)
                            return (trackID, data, data.flatMap(NSImage.init(data:)))
                        }
                    }
                }
            }
        }
    }
}
