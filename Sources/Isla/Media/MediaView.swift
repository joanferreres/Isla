import SwiftUI
import IslandCore
@MainActor struct ArtworkView:View {
 @ObservedObject var music:AppleMusicService
 let size:CGFloat
 @State private var artwork:NSImage?
 var body:some View {
 Group { if let artwork { Image(nsImage:artwork).resizable().scaledToFill() } else { Image(systemName:"music.note").resizable().scaledToFit().padding(size*0.22).foregroundStyle(.gray).background(Color(white:0.12)) } }
 .frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:size < 30 ? 4 : 14)).accessibilityLabel("Carátula de la canción actual")
 .onChange(of:music.state.artworkData,initial:true) { _,data in artwork=data.flatMap(NSImage.init(data:)) }
 }
}
@MainActor struct MediaView:View {
 @ObservedObject var music:AppleMusicService
 let island:IslandModel
 var body:some View {
 VStack(alignment:.leading,spacing:6) {
 HStack(alignment:.center,spacing:10) {
 ArtworkView(music:music,size:42)
 VStack(alignment:.leading,spacing:4) {
 Text(music.state.snapshot?.title ?? (music.enabled ? "Música en pausa" : "Música")).font(.system(size:12,weight:.semibold)).lineLimit(1)
 Text(music.state.snapshot?.artist ?? (music.enabled ? "Elige una canción" : "Conectar en Ajustes")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
 }.frame(maxWidth:.infinity,alignment:.leading)
 if music.enabled,music.state.snapshot != nil { EQModeMenu() }
 }
 if let snapshot=music.state.snapshot {
 TimelineView(.animation(minimumInterval:1,paused:!music.enabled || !snapshot.playing)) { context in ProgressView(value:music.displayPosition(at:context.date),total:max(1,snapshot.duration)).tint(.white) }
 HStack(spacing:0) {
 Button { music.send(.previous) } label: { Image(systemName:"backward.fill") }.accessibilityLabel("Anterior")
 .frame(maxWidth:.infinity)
 Button { music.send(.playPause) } label: { Image(systemName:snapshot.playing ? "pause.fill" : "play.fill") }.accessibilityLabel(snapshot.playing ? "Pausar" : "Reproducir")
 .frame(maxWidth:.infinity)
 Button { music.send(.next) } label: { Image(systemName:"forward.fill") }.accessibilityLabel("Siguiente")
 .frame(maxWidth:.infinity)
 if music.enabled,snapshot.source == .appleMusic {
 RecordPlaylistPicker(track:snapshot,island:island).id(snapshot.trackID)
 .frame(maxWidth:.infinity)
 }
 }.buttonStyle(.plain).font(.system(size:16)).frame(maxWidth:.infinity,minHeight:24)
 }
 if let error=music.error { Text(error).font(.caption2).foregroundStyle(.orange).lineLimit(3) }
 Spacer(minLength:0)
 }
 }
}

/// Labelled audio-mode pill for the notch: readable without knowing what the icon means.
@MainActor struct EQModeMenu:View {
 @ObservedObject private var eq=AdaptiveEQController.shared
 var body:some View {
 Menu {
 Text("Tipo de audio")
 Divider()
 Button { eq.enableAdaptive() } label: { Label("Adaptativo · se ajusta a la canción y a tu salida",systemImage:eq.adaptive ? "checkmark.circle.fill" : "waveform.path") }
 Button { eq.resetFlat() } label: { Label("Original · sin ecualizar",systemImage:eq.adaptive ? "speaker.wave.2" : "checkmark.circle.fill") }
 } label: {
 HStack(spacing:5) {
 Image(systemName:eq.adaptive ? "waveform.path.ecg" : "speaker.wave.2.fill").font(.system(size:11,weight:.semibold))
 VStack(alignment:.leading,spacing:0) {
 Text("AUDIO").font(.system(size:7,weight:.bold)).tracking(0.8).opacity(0.65)
 Text(eq.adaptive ? "Adaptativo" : "Original").font(.system(size:11,weight:.semibold))
 }
 Image(systemName:"chevron.down").font(.system(size:8,weight:.bold)).opacity(0.7)
 }
 .foregroundStyle(eq.adaptive ? Color.cyan : Color.white)
 .padding(.horizontal,9).padding(.vertical,5)
 .background(Capsule().fill((eq.adaptive ? Color.cyan : Color.white).opacity(0.14)))
 .overlay(Capsule().strokeBorder((eq.adaptive ? Color.cyan : Color.white).opacity(0.35),lineWidth:1))
 }
 .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
 .accessibilityLabel("Tipo de audio")
 .help(eq.adaptive ? "Adaptativo: ajusta graves, medios y agudos a cada canción y a tu salida (altavoces, auriculares, AirPods)" : "Original: sin ecualizar")
 }
}

/// Play button for the notch while nothing is playing: resumes the paused track or wakes the
/// last-used player (Apple Music or Spotify) in the background.
@MainActor struct MusicResumeButton:View {
 @ObservedObject var music:AppleMusicService
 var compact=false
 var body:some View {
 let paused=music.state.snapshot
 let target=music.resumeTarget
 Button { music.startPlayback() } label: {
 HStack(spacing:compact ? 8 : 10) {
 ZStack {
 Circle().fill(.white.opacity(0.14))
 if music.starting { ProgressView().controlSize(.small) }
 else { Image(systemName:"play.fill").font(.system(size:compact ? 11 : 15,weight:.bold)).offset(x:1) }
 }.frame(width:compact ? 26 : 38,height:compact ? 26 : 38)
 VStack(alignment:.leading,spacing:2) {
 Text(paused?.title ?? "Reproducir música").font(.system(size:compact ? 11 : 12,weight:.semibold)).lineLimit(1)
 Text(paused.map { "En pausa · \($0.source.title)" } ?? target.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
 }
 Spacer(minLength:0)
 }
 .padding(compact ? 6 : 10)
 .background(RoundedRectangle(cornerRadius:compact ? 12 : 16).fill(.white.opacity(0.06)))
 .contentShape(Rectangle())
 }
 .buttonStyle(.plain).disabled(music.starting)
 .accessibilityLabel(paused == nil ? "Reproducir en \(target.title)" : "Reanudar \(paused?.title ?? "")")
 }
}

/// Always-visible header pill (the home columns can be full of AI usage rows).
@MainActor struct MusicResumePill:View {
 @ObservedObject var music:AppleMusicService
 var body:some View {
 let paused=music.state.snapshot
 let target=music.resumeTarget
 Button { music.startPlayback() } label: {
 HStack(spacing:5) {
 if music.starting { ProgressView().controlSize(.mini) }
 else { Image(systemName:"play.fill").font(.system(size:10,weight:.bold)) }
 Text(paused?.title ?? target.title).lineLimit(1).frame(maxWidth:120)
 }
 .padding(.horizontal,9).frame(height:22)
 .background(Capsule().fill(.white.opacity(0.12)))
 .contentShape(Capsule())
 }
 .buttonStyle(.plain).disabled(music.starting).fixedSize()
 .accessibilityLabel(paused == nil ? "Reproducir en \(target.title)" : "Reanudar \(paused?.title ?? "")")
 .help(paused == nil ? "Reproducir en \(target.title)" : "Reanudar en \(paused!.source.title)")
 }
}
