import SwiftUI
import IslandCore
@MainActor struct IslandView: View {
 @ObservedObject var model:IslandModel
 @ObservedObject var preferences:PreferencesStore
 @ObservedObject var local:LocalStore
 @ObservedObject var music:AppleMusicService
 @ObservedObject var calendar:CalendarService
 @ObservedObject var activity:CodexActivityService
 @ObservedObject var usage:CodexUsageService
 @ObservedObject var statistics:StatisticsStore
 let airDrop:AirDropService
 let showRecordPlayer:() -> Void
 let settings:() -> Void
 @ObservedObject private var arrangement=DisplayArrangementService.shared
 @State private var selectedAI="Codex"
 /// An alert needs the full drawn notch for a moment on screens without one.
 @State private var alerting=false
 /// Moves the tab's calendar line along without anything else changing.
 @State private var minute=Date()
 var body:some View {
 let expanded=model.state.expanded
 let section=model.section
 let width=expanded ? model.expandedSize.width : model.compactSize.width
 let centerWidth=min(width,model.notchWidth)
 let wingWidth=min(model.sideWidth,max(0,(width-centerWidth)/2))
 let playing=music.state.snapshot?.playing == true
 let reminder=calendar.reminder
 let reduced=preferences.value.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
 let handle=VirtualNotch.showsHandle(physicalNotch:model.hasPhysicalNotch,expanded:expanded,sideWidth:model.sideWidth,peeking:model.peeking || alerting)
 // Hidden at rest; under the pointer it grows out of the top edge with the most useful line.
 let info = !model.hasPhysicalNotch && !expanded && !handle && model.sideWidth == 0 ? tabInfo : nil
 let shownWidth=handle ? VirtualNotch.handle.width : width
 let shownHeight=handle ? VirtualNotch.handle.height : expanded ? model.expandedSize.height : model.compactSize.height
 let radius:CGFloat=handle ? 4 : expanded ? 24 : 12
 VStack(spacing:0) {
 if expanded {
 Color.clear.frame(height:model.headerHeight)
 HStack(spacing:width>=600 ? 10 : 5) {
 ForEach(islandTabs,id:\.self) { tab in Button { model.section=tab } label: { HStack(spacing:4) { Image(systemName:tab == "Inicio" ? "square.grid.2x2.fill" : tab == "Archivos" ? "tray.fill" : "sparkles");if width>=600 { Text(tab) } }.padding(.horizontal,7).padding(.vertical,5).background(section == tab ? Color.white.opacity(0.12) : .clear,in:Capsule()) }.accessibilityLabel(tab).foregroundStyle(section == tab ? .white : .gray) }
 Spacer(minLength:0)
 if music.enabled && !playing { MusicResumePill(music:music) }
 Button { preferences.value.aiNotificationMode=preferences.value.aiNotificationMode.next } label: {
 Image(systemName:preferences.value.aiNotificationMode == .none ? "moon.fill" : preferences.value.aiNotificationMode == .visual ? "moon.stars.fill" : "moon")
 .frame(width:24,height:28)
 .foregroundStyle(preferences.value.aiNotificationMode == .sound ? Color.white : Color.mint)
 }
 .accessibilityLabel("Modo luna · avisos")
 .accessibilityValue(preferences.value.aiNotificationMode.title)
 .help(preferences.value.aiNotificationMode.title+" · Cambiar a "+preferences.value.aiNotificationMode.next.title)
 if !arrangement.externals.isEmpty {
 Menu { DisplaySideMenu(arrangement:arrangement) } label: { Image(systemName:"display.2").frame(width:24,height:28) }
 .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
 .accessibilityLabel("Lado del monitor externo")
 .help("¿Por qué lado del MacBook pasa el ratón al monitor?")
 }
 Button(action:showRecordPlayer) { Image(systemName:"record.circle").frame(width:24,height:28) }
 .accessibilityLabel("Abrir tocadiscos")
 .help("Abrir tocadiscos")
 Button { model.toggle() } label: { Image(systemName:model.state.pinned ? "pin.fill" : "pin").frame(width:24,height:28) }.accessibilityLabel("Fijar")
 Button(action:settings) { Image(systemName:"gearshape").frame(width:24,height:28) }.accessibilityLabel("Ajustes")
 Button { model.close() } label: { Image(systemName:"xmark").frame(width:24,height:28) }.accessibilityLabel("Cerrar")
 }.buttonStyle(.plain).font(.system(size:11,weight:.medium))
 .padding(.horizontal,18).frame(height:30)
 } else {
 HStack(spacing:0) {
 if let event=reminder {
 HStack(spacing:5) { Image(systemName:"calendar").foregroundStyle(.mint);Text("\(calendar.reminderMinutes) min").font(.system(size:11,weight:.semibold)) }.frame(width:wingWidth)
 Spacer(minLength:0).frame(width:centerWidth)
 Text(event.title).font(.system(size:11,weight:.semibold)).lineLimit(1).padding(.horizontal,6).frame(width:wingWidth).help(event.title+" · "+event.start.formatted(date:.omitted,time:.shortened)).accessibilityLabel("Próximo evento: \(event.title), en \(calendar.reminderMinutes) minutos")
 } else {
 if playing { ArtworkView(music:music,size:20).frame(width:wingWidth) }
 Spacer(minLength:0).frame(width:centerWidth)
 if playing { Image(systemName:activity.latest != nil ? "checkmark" : activity.activeCount > 0 ? "ellipsis" : "waveform").font(.system(size:13)).frame(width:wingWidth) }
 }
 }.frame(height:model.headerHeight).frame(maxWidth:.infinity).opacity(handle ? 0 : 1)
 }
 if expanded {
 VStack(spacing:8) {
 if let done=activity.latest,section == "IA" { let source=done.source ?? .codex;Button("\(source.title) ha terminado · Abrir") { activity.open(source) }.buttonStyle(.plain).font(.caption).foregroundStyle(Color(red:source.rgb.r,green:source.rgb.g,blue:source.rgb.b)) }
 if section == "Archivos",preferences.value.filesEnabled { ShelfView(store:local,model:model,airDrop:airDrop) }
 else if section == "Inicio" { HomeView(model:model,music:music,calendar:calendar,preferences:preferences,usage:usage,activity:activity,openCodex:{ selectedAI=$0;model.section="IA" }).frame(maxWidth:.infinity,maxHeight:.infinity) }
 else if section == "IA" { AIUsageView(usage:usage,activity:activity,statistics:statistics,selected:$selectedAI) }
 else if section == "Archivos" {
  VStack(spacing:8) {
   Image(systemName:"tray").font(.largeTitle)
   Text("Activa la bandeja de archivos en Ajustes → Módulos").foregroundStyle(.secondary)
  }.frame(maxWidth:.infinity,maxHeight:.infinity)
 }
 else { VStack(spacing:8) { Image(systemName:section == "Codex" ? "terminal" : "music.note").font(.largeTitle);Text(section == "Codex" ? "Conecta Codex desde Ajustes" : "Conecta Música y Calendario desde Ajustes").foregroundStyle(.secondary) }.frame(maxWidth:.infinity,maxHeight:.infinity) }
 if let message=local.message { Text(message).font(.caption).foregroundStyle(.orange) }
 }.padding(.horizontal,18).padding(.top,8).padding(.bottom,12).frame(maxHeight:.infinity)
 .transition(.opacity.combined(with:.scale(scale:reduced ? 1 : 0.96,anchor:.top)))
 }
 }.frame(width:shownWidth,height:shownHeight,alignment:.top).clipped()
 .foregroundStyle(.white).background(.black,in:UnevenRoundedRectangle(bottomLeadingRadius:radius,bottomTrailingRadius:radius))
 // On a dark menu bar or wallpaper the drawn notch still needs an edge.
 .overlay { if !model.hasPhysicalNotch { UnevenRoundedRectangle(bottomLeadingRadius:radius,bottomTrailingRadius:radius).strokeBorder(.white.opacity(0.12),lineWidth:1) } }
 .overlay { if let info { VirtualNotchTab(info:info).transition(.opacity) } }
 .task(id:model.hasPhysicalNotch) {
 guard !model.hasPhysicalNotch else { return }
 while !Task.isCancelled { try? await Task.sleep(for:.seconds(30));minute=Date() }
 }
 .overlay {
 CompletionRailView(trigger:activity.completionPulse,enabled:preferences.value.aiVisualEnabled,source:activity.completionSource,reduceMotion:reduced,cornerRadius:expanded ? 24 : 12,notchWidth:model.notchWidth,notchHeight:model.headerHeight,physicalNotch:model.hasPhysicalNotch)
 }
 .opacity(handle ? 0 : 1)
 .shadow(color:.black.opacity(expanded ? 0.3 : 0),radius:12,y:6)
 .animation(reduced ? .easeOut(duration:0.15) : .spring(response:0.35,dampingFraction:0.9),value:model.compactSize)
 .animation(reduced ? .easeOut(duration:0.15) : .spring(response:0.3,dampingFraction:0.85),value:handle)
 .onChange(of:activity.completionPulse) { _,pulse in
 guard pulse != nil,!model.hasPhysicalNotch else { return }
 alerting=true
 Task { try? await Task.sleep(for:.seconds(4));alerting=false }
 }
 .animation(reduced ? .easeOut(duration:0.15) : .spring(response:expanded ? 0.38 : 0.32,dampingFraction:expanded ? 0.8 : 0.9),value:expanded)
 .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
 .coordinateSpace(name:"island")
 .preferredColorScheme(.dark)
 .contentShape(Rectangle())
 .contextMenu {
 Picker("Modo luna",selection:$preferences.value.aiNotificationMode) {
 ForEach(AINotificationMode.allCases,id:\.self) { mode in Text(mode.title).tag(mode) }
 }
 Button(model.state.pinned ? "Desfijar isla" : "Fijar isla") { model.toggle() }
 if !arrangement.externals.isEmpty { Menu("Monitor externo") { DisplaySideMenu(arrangement:arrangement) } }
 Divider()
 Button("Ajustes…",action:settings)
 Divider()
 Button("Salir de Isla") { NSApp.terminate(nil) }
 }
 .onExitCommand { model.close() }
 .onChange(of:preferences.value.filesEnabled) { _, enabled in
  if !enabled, model.section == "Archivos" { model.section = "Inicio" }
 }
 }
 private var tabInfo:NotchTabInfo? {
 let accounts=AIUsageAccounts.shared
 var usage:[(name:String,percent:Double)]=[]
 if let codex=self.usage.snapshot { usage += codex.windows.map { ("Codex",$0.usedPercent) } }
 for service in [accounts.claude,accounts.cursor,accounts.antigravity] where !service.isStale() {
 usage += (service.snapshot?.windows ?? []).map { (service.provider.title,$0.usedPercent) }
 }
 return NotchTabInfo.pick(now:minute,working:activity.activeCount > 0 ? "Codex" : nil,events:calendar.upcomingEvents,usage:usage)
 }
 private var islandTabs:[String] {
  preferences.value.filesEnabled ? ["Inicio","Archivos","IA"] : ["Inicio","IA"]
 }
}


/// One choice per side for each external monitor; the current side is ticked.
private struct DisplaySideMenu:View {
 @ObservedObject var arrangement:DisplayArrangementService
 var body:some View {
 ForEach(arrangement.externals) { display in
 Section(arrangement.externals.count > 1 ? display.name : "\(display.name) · respecto al MacBook") {
 ForEach(DisplaySide.allCases,id:\.self) { side in
 Toggle(isOn:Binding(get:{ display.side == side },set:{ if $0 { arrangement.place(display.id,on:side) } })) { Label(side.title,systemImage:side.symbol) }
 }
 }
 }
 }
}

/// A drawn notch under the pointer: one short line, see NotchTabInfo.
private struct VirtualNotchTab:View {
 let info:NotchTabInfo
 var body:some View {
 HStack(spacing:5) {
 switch info {
 case .working(let name):
 Circle().fill(.mint).frame(width:5,height:5)
 Text("\(name) trabajando")
 case .event(let title,let start,let ongoing):
 Image(systemName:"calendar").foregroundStyle(.mint)
 Text(ongoing ? "Ahora" : start.formatted(date:.omitted,time:.shortened)).monospacedDigit()
 Text(title).lineLimit(1).foregroundStyle(.white.opacity(0.8))
 case .limit(let name,let percent):
 Image(systemName:"gauge.with.dots.needle.67percent").foregroundStyle(.orange)
 Text("\(name) \(percent) %").monospacedDigit()
 }
 }
 .font(.system(size:11,weight:.semibold))
 .foregroundStyle(.white)
 .padding(.horizontal,10)
 .frame(maxWidth:.infinity,maxHeight:.infinity)
 .allowsHitTesting(false)
 }
}
