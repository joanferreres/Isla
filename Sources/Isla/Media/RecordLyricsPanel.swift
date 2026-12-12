import SwiftUI
import IslandCore

/// Lyrics beside the disc (in place of the mixer), synced to the song when LRCLIB has timings.
@MainActor struct RecordLyricsPanel: View {
    @ObservedObject var music: AppleMusicService
    @ObservedObject private var lyrics = LyricsService.shared
    @ObservedObject private var eq = AdaptiveEQController.shared
    let palette: RecordPlayerPalette
    let snapshot: MediaSnapshot?
    let ticking: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LETRA").font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(palette.ink.opacity(0.6))
                Spacer(minLength: 0)
                Button { eq.setKaraoke(!eq.karaoke) } label: {
                    Label("Karaoke", systemImage: "music.mic").font(.caption.weight(.semibold))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(eq.karaoke ? palette.accent.opacity(0.85) : palette.ink.opacity(0.10)))
                        .foregroundStyle(eq.karaoke ? Color.black : palette.ink)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(eq.karaoke ? "Salir del karaoke" : "Activar karaoke")
                .help("Karaoke: baja la voz de la canción y muestra la letra en grande")
            }
            LyricsSyncControl(palette: palette, trackID: snapshot?.trackID, compact: true)
            LyricsBody(music: music, palette: palette, snapshot: snapshot, ticking: ticking, large: false)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18).fill(palette.ink.opacity(0.05)))
        .onAppear { lyrics.load(snapshot) }
        .onChange(of: snapshot?.trackID) { _, _ in lyrics.load(snapshot) }
    }
}

/// Full-stage karaoke: big lines with the sung part filling in, voice lowered by Isla.
@MainActor struct RecordKaraokeStage: View {
    @ObservedObject var music: AppleMusicService
    @ObservedObject private var eq = AdaptiveEQController.shared
    @ObservedObject private var lyrics = LyricsService.shared
    let palette: RecordPlayerPalette
    let snapshot: MediaSnapshot?
    let ticking: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Label("Karaoke", systemImage: "music.mic").font(.headline).foregroundStyle(palette.accent)
                Text(voiceNote).font(.caption).foregroundStyle(palette.ink.opacity(0.6)).lineLimit(2)
                Spacer(minLength: 0)
                Button { eq.setKaraoke(false) } label: {
                    Label("Salir", systemImage: "xmark").font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(palette.ink.opacity(0.12)))
                }
                .buttonStyle(.plain).foregroundStyle(palette.ink)
                .keyboardShortcut(.escape, modifiers: [])
                .accessibilityLabel("Salir del karaoke")
            }
            HStack(spacing: 18) {
                HStack(spacing: 8) {
                    Image(systemName: "person.wave.2").foregroundStyle(palette.ink.opacity(0.7))
                    Text("Voz").font(.caption.weight(.semibold)).foregroundStyle(palette.ink.opacity(0.8))
                    Slider(value: Binding(get: { eq.karaokeVoice }, set: { eq.setKaraokeVoice($0) }), in: 0...1.5)
                        .tint(palette.accent).frame(width: 180)
                        .accessibilityLabel("Volumen de la voz del cantante")
                        .accessibilityValue("\(Int(eq.karaokeVoice * 100)) %")
                    Text(voiceLabel).font(.caption.monospacedDigit()).foregroundStyle(palette.ink.opacity(0.65))
                        .frame(width: 64, alignment: .leading)
                }
                .help("Mueve a la izquierda para quitar la voz del cantante, a la derecha para subirla")
                Spacer(minLength: 0)
                LyricsSyncControl(palette: palette, trackID: snapshot?.trackID, compact: false)
            }
            LyricsBody(music: music, palette: palette, snapshot: snapshot, ticking: ticking, large: true)
        }
        .padding(.horizontal, 40).padding(.vertical, 22)
        // Opaque on purpose: a live blur over the spinning disc cost frames and made the music stutter.
        .background(RoundedRectangle(cornerRadius: 24).fill(Color(nsColor: palette.background)))
        .background(RoundedRectangle(cornerRadius: 24).fill(Color.black.opacity(0.4)))
        .onAppear { lyrics.load(snapshot) }
        .onChange(of: snapshot?.trackID) { _, _ in lyrics.load(snapshot) }
    }

    private var voiceLabel: String {
        let value = eq.karaokeVoice
        if value < 0.05 { return "Sin voz" }
        if abs(value - 1) < 0.05 { return "Original" }
        return "\(Int((value * 100).rounded())) %"
    }

    private var voiceNote: String {
        if eq.running { return "Isla ajusta la voz" }
        if let status = eq.status, !status.isEmpty { return status }
        return "Preparando el audio…"
    }
}

@MainActor private struct LyricsBody: View {
    @ObservedObject var music: AppleMusicService
    @ObservedObject private var lyrics = LyricsService.shared
    private let eq = AdaptiveEQController.shared
    let palette: RecordPlayerPalette
    let snapshot: MediaSnapshot?
    let ticking: Bool
    let large: Bool

    var body: some View {
        switch lyrics.phase {
        case .idle, .loading:
            centred { ProgressView().controlSize(.small) }
        case .missing:
            centred { note("No hay letra para esta canción.") }
        case .failed(let message):
            centred {
                VStack(spacing: 8) {
                    note(message)
                    Button("Reintentar") { lyrics.retry(snapshot) }.buttonStyle(.plain).foregroundStyle(palette.accent)
                }
            }
        case .ready(let text):
            if text.instrumental && text.isEmpty { centred { note("Instrumental ♪") } }
            else if text.synced { synced(text) }
            else { plain(text) }
        }
    }

    private func centred<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(large ? .title3 : .callout).foregroundStyle(palette.ink.opacity(0.6)).multilineTextAlignment(.center)
    }

    private func synced(_ text: Lyrics) -> some View {
        TimelineView(.animation(minimumInterval: large ? 1.0 / 30 : 0.1, paused: !ticking)) { context in
            // What you hear: the player's position, minus Isla's own audio delay while it processes
            // the sound, plus a small lead so a line lights up as it starts, plus this song's correction.
            let position = music.displayPosition(at: context.date) - eq.playbackDelay + 0.2
                + lyrics.offset(for: snapshot?.trackID)
            let current = text.index(at: position)
            // Singers attack a line's first syllable a touch before its timestamp.
            // Always for the line on screen, so the lead never empties it just before the switch.
            let fill = current.map { text.progress(ofLine: $0, at: position + 0.1, duration: snapshot?.duration ?? 0) } ?? 0
            ScrollViewReader { reader in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: large ? .center : .leading, spacing: large ? 18 : 10) {
                        Color.clear.frame(height: large ? 60 : 30)
                        ForEach(Array(text.lines.enumerated()), id: \.offset) { index, line in
                            lineView(line.text.isEmpty ? "♪" : line.text, index: index, current: current, fill: fill)
                                .id(index)
                                .onTapGesture { cue(to: line.time) }
                        }
                        Color.clear.frame(height: large ? 120 : 60)
                    }
                    .frame(maxWidth: .infinity, alignment: large ? .center : .leading)
                }
                .onChange(of: current) { _, index in
                    guard let index else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { reader.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.35)) }
                }
                .onAppear { if let current { reader.scrollTo(current, anchor: UnitPoint(x: 0.5, y: 0.35)) } }
            }
        }
    }

    @ViewBuilder private func lineView(_ words: String, index: Int, current: Int?, fill: Double) -> some View {
        let isCurrent = index == current
        let font: Font = large ? .system(size: isCurrent ? 34 : 24, weight: .bold, design: .rounded)
                               : .system(size: isCurrent ? 15 : 13, weight: isCurrent ? .semibold : .regular)
        let text = Text(words).font(font).multilineTextAlignment(large ? .center : .leading)
        if isCurrent && large {
            // One row so the fill sweeps the line once, left to right.
            let text = Text(words).font(font).lineLimit(1).minimumScaleFactor(0.45)
            // Karaoke fill: the sung part lights up left to right.
            text.foregroundStyle(palette.ink.opacity(0.35))
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        text.foregroundStyle(palette.accent)
                            .mask(alignment: .leading) { Rectangle().frame(width: geometry.size.width * fill) }
                    }
                }
        } else {
            text.foregroundStyle(palette.ink.opacity(isCurrent ? 1 : (current.map { index < $0 } ?? false) ? 0.3 : 0.5))
        }
    }

    private func plain(_ text: Lyrics) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: large ? .center : .leading, spacing: large ? 10 : 6) {
                ForEach(Array(text.plain.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line).font(large ? .title2.weight(.semibold) : .callout)
                        .foregroundStyle(palette.ink.opacity(0.85)).multilineTextAlignment(large ? .center : .leading)
                }
                Text("Letra sin sincronizar").font(.caption2).foregroundStyle(palette.ink.opacity(0.4)).padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: large ? .center : .leading)
        }
    }

    private func cue(to time: Double) {
        guard let snapshot, snapshot.duration > 0 else { return }
        music.cue(to: max(0, time - 0.1) / snapshot.duration, trackID: snapshot.trackID)
    }
}

/// Shows the karaoke stage over the turntable only while karaoke is on.
@MainActor struct KaraokeOverlay: View {
    @ObservedObject var music: AppleMusicService
    @ObservedObject private var eq = AdaptiveEQController.shared
    let palette: RecordPlayerPalette
    let snapshot: MediaSnapshot?
    let ticking: Bool
    var body: some View {
        if eq.karaoke {
            RecordKaraokeStage(music: music, palette: palette, snapshot: snapshot, ticking: ticking)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
    }
}

/// Moves the lyrics earlier/later for this song when LRCLIB's timing does not match the version playing.
@MainActor struct LyricsSyncControl: View {
    @ObservedObject private var lyrics = LyricsService.shared
    let palette: RecordPlayerPalette
    let trackID: String?
    let compact: Bool

    var body: some View {
        let offset = lyrics.offset(for: trackID)
        HStack(spacing: 6) {
            if !compact { Text("Sincronía").font(.caption.weight(.semibold)).foregroundStyle(palette.ink.opacity(0.8)) }
            nudge("minus", "Retrasar la letra medio segundo", -0.5)
            Text(offset == 0 ? "a tiempo" : String(format: "%+.1f s", offset))
                .font(.caption2.monospacedDigit()).foregroundStyle(palette.ink.opacity(0.65))
                .frame(minWidth: 50)
                .onTapGesture(count: 2) { lyrics.nudge(trackID, by: -offset) }
            nudge("plus", "Adelantar la letra medio segundo", 0.5)
        }
        .help("Si la letra va tarde, pulsa +; si va adelantada, pulsa −. Doble clic en el número para reiniciar.")
    }

    private func nudge(_ symbol: String, _ label: String, _ delta: Double) -> some View {
        Button { lyrics.nudge(trackID, by: delta) } label: {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(palette.ink.opacity(0.10)))
        }
        .buttonStyle(.plain).foregroundStyle(palette.ink)
        .accessibilityLabel(label)
    }
}
