import AppKit
import SwiftUI
import Combine
import IslandCore
@MainActor final class AppCoordinator: NSObject, NSApplicationDelegate {
 let preferences = PreferencesStore()
 let local = LocalStore()
 let music = AppleMusicService()
 private let recordWidget = RecordWidgetState()
 let activity = CodexActivityService()
 let usage = CodexUsageService()
 let statistics = StatisticsStore()
 let updates = AppUpdateService()
 let approvals = ApprovalCenter()
 private let chatGPT = ChatGPTNotificationWatcher()
 private var approvalPanel:ApprovalPanelController?
 private lazy var recordPlayer = RecordPlayerWindow(music: music, preferences: preferences)
 private var updateMenuItem:NSMenuItem?
 private var checkUpdateMenuItem:NSMenuItem?
 lazy var screenshots=ScreenshotService(onCapture:{ _ in })
 lazy var calendar = CalendarService(preferences:preferences)
 lazy var lid = LidEffectController(preferences:preferences)
 private var appliedPreferences:Preferences?
 var integrationSubscriptions = Set<AnyCancellable>()
 var displays: DisplayCoordinator?
 var status: NSStatusItem?
 var settings: NSWindow?
 func applicationDidFinishLaunching(_ notification: Notification) {
 if !UserDefaults.standard.bool(forKey:"compactClickLayoutApplied") {
 if preferences.value.expandedWidth == 600 { preferences.value.expandedWidth=640 }
 UserDefaults.standard.set(true,forKey:"compactClickLayoutApplied")
 }
 if !UserDefaults.standard.bool(forKey:"recordDesktopPreferenceMigrated") {
 preferences.value.recordDesktopEnabled = UserDefaults.standard.bool(forKey:"recordPlayer.desktopEnabled")
 UserDefaults.standard.set(true,forKey:"recordDesktopPreferenceMigrated")
 }
 AdaptiveEQController.shared.configure(preferences: preferences, music: music)
 _ = DisplayArrangementService.shared
 let isInFront:(AlertSource) -> Bool = { source in NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(source.bundleIDs.contains) ?? false }
 approvals.isInFront=isInFront
 activity.isInFront=isInFront
 chatGPT.onNotification = { [weak self] in self?.activity.chatNotified() }
 NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didActivateApplicationNotification).sink { [weak self] note in
 guard let id=(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier,
 let source=AlertSource.allCases.first(where:{ $0.bundleIDs.contains(id) }) else { return }
 self?.approvals.cameToFront(source)
 if let latest=self?.activity.latest,(latest.source ?? .codex) == source { self?.activity.latest=nil }
 }.store(in:&integrationSubscriptions)
 approvals.onArrival = { [weak self] request in self?.activity.notify(request.source) }
 activity.alreadyAnnounced = { [weak self] event in event.source == .claude && self?.approvals.consumeAnnounced(session:event.sessionID) == true }
 activity.onQuestion = { [weak self] question in if self?.preferences.value.claudeQuestionsEnabled == true { self?.approvals.show(question) } }
 approvals.onQuestion = { [weak self] question in self?.activity.notify(question.source) }
 approvalPanel=ApprovalPanelController(center:approvals,openApp:{ [weak self] in self?.activity.open($0) },openUsage:{ [weak self] in self?.displays?.open(section:"IA") })
 let usageAlerts=UsageAlertService.shared
 usageAlerts.announces = { [weak self] in self.map { $0.preferences.value.usageAlertsEnabled && $0.preferences.value.aiVisualEnabled } ?? false }
 usageAlerts.onAlert = { [weak self] alert in self?.approvals.show(alert);self?.activity.notify(alert.source) }
 usageAlerts.watch(codex:usage,accounts:AIUsageAccounts.shared)
 music.$state.sink { [weak self] state in self?.recordWidget.update(state) }.store(in:&integrationSubscriptions)
 activity.onCompletion = { [weak self] event in if (event.source ?? .codex) == .codex { self?.statistics.record(event) } }
 usage.onSnapshot = { [weak self] snapshot in self?.statistics.record(snapshot) }
 displays = DisplayCoordinator(preferences: preferences, local: local, music: music, calendar: calendar, activity: activity, usage: usage, statistics: statistics, showRecordPlayer: { [weak self] in self?.openRecordPlayer() }, settings: { [weak self] in self?.showSettings() })
 displays?.reconcile()
 local.$loaded.filter{$0}.first().sink { [weak self] _ in
 guard let self else { return }
 let folder=self.screenshots.folder.resolvingSymlinksInPath()
 let captured=self.local.document.files.filter{$0.url.deletingLastPathComponent().resolvingSymlinksInPath() == folder}
 for item in captured { self.local.removeFile(item.id) }
 }.store(in:&integrationSubscriptions)
 preferences.$value.sink { [weak self] value in
 guard let self else { return };let old=self.appliedPreferences;self.appliedPreferences=value
 AIUsageAccounts.shared.apply(value)
 self.screenshots.copyToClipboard=value.screenshotClipboardEnabled
 if old?.musicSource != value.musicSource { self.music.setSourcePreference(value.musicSource) }
 if old?.screenshotsEnabled != value.screenshotsEnabled {
 if value.screenshotsEnabled { do { try self.screenshots.start(copyToClipboard:value.screenshotClipboardEnabled) } catch { self.screenshots.error="No se pudo acceder a Escritorio/capturas." } }
 else { self.screenshots.stop() }
 }
 if old?.musicEnabled != value.musicEnabled { if value.musicEnabled { self.music.connect() } else { self.music.disconnect() } }
 if old?.calendarEnabled != value.calendarEnabled { if value.calendarEnabled { self.calendar.connect() } else { self.calendar.disconnect() } }
 else if old?.selectedCalendarIDs != value.selectedCalendarIDs { self.calendar.refresh() }
 self.activity.soundEnabled=value.aiSoundEnabled
 self.activity.completionHighlightEnabled = value.aiVisualEnabled
 self.activity.completionNoticeEnabled = value.aiVisualEnabled
 if !value.aiVisualEnabled { self.activity.latest=nil }
 self.approvals.enabled=value.aiVisualEnabled
 self.chatGPT.enabled=value.codexEnabled && value.aiNotificationMode != .none
 self.activity.watchesCodex=value.codexEnabled;self.activity.watchesClaude=value.claudeEnabled;self.activity.watchesAntigravity=value.antigravityEnabled
 if old?.claudeEnabled != value.claudeEnabled || old?.codexEnabled != value.codexEnabled || old?.antigravityEnabled != value.antigravityEnabled { if value.codexEnabled || value.claudeEnabled || value.antigravityEnabled { self.activity.connect() } else { self.activity.disconnect() } }
 if old?.codexEnabled != value.codexEnabled { if value.codexEnabled { self.usage.connect() } else { self.usage.disconnect() } }
 if old?.lidEffectEnabled != value.lidEffectEnabled { if value.lidEffectEnabled { Task { await self.lid.enable(requestPermission:old != nil) } } else { self.lid.disable() } }
 if old?.recordDesktopEnabled != value.recordDesktopEnabled {
  self.recordPlayer.applyDesktopEnabled(value.recordDesktopEnabled)
 }
 }.store(in:&integrationSubscriptions)

 let center=NSWorkspace.shared.notificationCenter
 Publishers.Merge(center.publisher(for:NSWorkspace.willSleepNotification),center.publisher(for:NSWorkspace.screensDidSleepNotification)).sink { [weak self] _ in
 guard let self else { return };self.music.pauseForSleep();self.activity.pauseForSleep();self.usage.pause();AIUsageAccounts.shared.suspend();self.lid.suspend();self.updates.suspend();self.approvals.dismissAll()
 }.store(in:&integrationSubscriptions)
 Publishers.Merge(center.publisher(for:NSWorkspace.didWakeNotification),center.publisher(for:NSWorkspace.screensDidWakeNotification)).sink { [weak self] _ in
 guard let self else { return };let value=self.preferences.value
 self.updates.start()
 AIUsageAccounts.shared.resume(value)
 if value.musicEnabled { self.music.connect() };if value.codexEnabled || value.claudeEnabled || value.antigravityEnabled { self.activity.connect() };if value.codexEnabled { self.usage.resume();self.usage.connect() };if value.lidEffectEnabled { Task { await self.lid.enable() } }
 }.store(in:&integrationSubscriptions)
 installMainMenu()
 status = NSStatusBar.system.statusItem(withLength: 28)
 status?.button?.image = Self.menuBarIcon()
 status?.button?.setAccessibilityLabel("Isla")
 status?.button?.toolTip="Isla"
 let menu = NSMenu()
 for (title, action) in [("Abrir Isla", #selector(openIsland)), ("Tocadiscos…", #selector(openRecordPlayer)), ("Ajustes…", #selector(openSettings)), ("Salir", #selector(quit))] {
 let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
 }
 menu.insertItem(makeDesktopMenuItem(),at:2)
 updateMenuItem=NSMenuItem(title:"",action:#selector(downloadUpdate),keyEquivalent:"")
 updateMenuItem?.target=self;updateMenuItem?.isHidden=true
 menu.insertItem(updateMenuItem!,at:menu.items.count-1)
 checkUpdateMenuItem=NSMenuItem(title:"Buscar actualizaciones…",action:#selector(checkForUpdates),keyEquivalent:"")
 checkUpdateMenuItem?.target=self;menu.insertItem(checkUpdateMenuItem!,at:menu.items.count-1)
 status?.menu = menu
 recordPlayer.restoreDesktop()
 updates.onAvailable={ [weak self] in
 guard let self,self.preferences.value.aiVisualEnabled,NSApp.modalWindow == nil,
 let update=self.updates.claimAutomaticNotice() else { return }
 self.presentUpdate(update)
 }
 Publishers.CombineLatest(updates.$available,updates.$checking).sink { [weak self] update,checking in
 guard let self else { return }
 self.updateMenuItem?.title=update.map { "Actualizar a \($0.version)…" } ?? ""
 self.updateMenuItem?.isHidden=update == nil
 self.checkUpdateMenuItem?.isEnabled = !checking
 self.status?.button?.image=Self.menuBarIcon(updateAvailable:update != nil)
 self.status?.button?.toolTip=update.map { "Isla · Versión \($0.version) disponible" } ?? "Isla"
 }.store(in:&integrationSubscriptions)
 updates.start()
 // Last, so the notification mode is already applied when the first request arrives.
 approvals.listen()
 }
 func applicationWillTerminate(_ notification:Notification) { approvals.stop();chatGPT.stop() }
 /// Static vector version of the app mark, legible at menu-bar size.
 private static func menuBarIcon(updateAvailable:Bool=false) -> NSImage {
 let image=NSImage(size:NSSize(width:24,height:18),flipped:false) { _ in
 let outer=NSBezierPath(roundedRect:NSRect(x:1,y:3,width:22,height:12),xRadius:6,yRadius:6)
 let cyan=NSColor(srgbRed:0.05,green:0.88,blue:0.95,alpha:1)
 let violet=NSColor(srgbRed:0.66,green:0.32,blue:1,alpha:1)
 NSGradient(starting:cyan,ending:violet)?.draw(in:outer,angle:0)
 NSColor(srgbRed:0.04,green:0.05,blue:0.07,alpha:1).setFill()
 NSBezierPath(roundedRect:NSRect(x:2.5,y:4.5,width:19,height:9),xRadius:4.5,yRadius:4.5).fill()
 NSColor.white.setFill()
 NSBezierPath(roundedRect:NSRect(x:8.5,y:8,width:7,height:2),xRadius:1,yRadius:1).fill()
 if updateAvailable {
 NSColor.systemGreen.setFill();NSBezierPath(ovalIn:NSRect(x:18,y:12,width:6,height:6)).fill()
 }
 return true
 }
 image.isTemplate=false
 return image
 }
 func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
 Task { let savedLocal = await local.flush(); let savedStatistics = await statistics.flush(); let saved = savedLocal && savedStatistics; if !saved { displays?.open() }; sender.reply(toApplicationShouldTerminate:saved) }
 return .terminateLater
 }
 func installMainMenu() {
 let root = NSMenu(); let appMenu = NSMenu(); let appItem = NSMenuItem(); appItem.submenu = appMenu; root.addItem(appItem)
 appMenu.addItem(makeDesktopMenuItem())
 let settingsItem = NSMenuItem(title:"Ajustes…",action:#selector(openSettings),keyEquivalent:","); settingsItem.target=self; appMenu.addItem(settingsItem)
 let quitItem = NSMenuItem(title:"Salir de Isla",action:#selector(quit),keyEquivalent:"q"); quitItem.target = self; appMenu.addItem(quitItem)
 let editMenu = NSMenu(title:"Edición"); let editItem = NSMenuItem(title:"Edición",action:nil,keyEquivalent:""); editItem.submenu = editMenu; root.addItem(editItem)
 for (title, selector, key) in [("Deshacer","undo:","z"),("Cortar","cut:","x"),("Copiar","copy:","c"),("Pegar","paste:","v"),("Seleccionar todo","selectAll:","a")] { editMenu.addItem(NSMenuItem(title:title,action:NSSelectorFromString(selector),keyEquivalent:key)) }
 NSApp.mainMenu = root
 }
 private func makeDesktopMenuItem() -> NSMenuItem {
 let item=NSMenuItem(title:"Tocadiscos en el escritorio",action:#selector(toggleRecordDesktop),keyEquivalent:"")
 item.target=self
 recordPlayer.desktopEnabled.sink { [weak item] enabled in item?.state = enabled ? .on : .off }.store(in:&integrationSubscriptions)
 return item
 }
 @objc func downloadUpdate() { updates.openDownload() }
 @objc func checkForUpdates() {
 guard !updates.checking else { return }
 Task {
 await updates.check(force:true)
 if let update=updates.available { _ = updates.claimAutomaticNotice();presentUpdate(update) } else {
 let alert=NSAlert();alert.messageText=updates.error == nil ? "Isla está actualizada" : "No se pudo comprobar la actualización"
 alert.informativeText=updates.error ?? "Tienes Isla \(updates.currentVersion). No hay una versión más reciente publicada."
 alert.addButton(withTitle:"Aceptar");NSApp.activate(ignoringOtherApps:true);alert.runModal()
 }
 }
 }
 private func presentUpdate(_ update:IslandCore.AppUpdate) {
 let alert=NSAlert();alert.messageText="Nueva versión de Isla"
 alert.informativeText="Isla \(update.version) está disponible. Tienes la versión \(updates.currentVersion). Descárgala desde GitHub y sustituye la app en Aplicaciones."
 alert.addButton(withTitle:"Descargar actualización");alert.addButton(withTitle:"Más tarde")
 NSApp.activate(ignoringOtherApps:true)
 if alert.runModal() == .alertFirstButtonReturn { updates.openDownload() }
 }
 @objc func openIsland() { displays?.open() }
 func application(_ application:NSApplication,open urls:[URL]) {
  for url in urls where url.scheme == "isla" {
   switch url.host?.lowercased() {
   case "tocadiscos": openRecordPlayer()
   // Buttons of the widget.
   case "musica":
    guard music.enabled else { break }
    switch url.lastPathComponent { case "anterior": music.send(.previous);case "siguiente": music.send(.next);case "pausa": music.send(.playPause);default: break }
   case "alert","aviso": activity.previewNotification(source:AlertSource(rawValue:url.lastPathComponent.lowercased()) ?? .codex)
   case "limite":
    let source=AlertSource(rawValue:url.lastPathComponent.lowercased()) ?? .claude
    previewUsageAlert(source)
   case "ajustes","settings": showSettings(page: SettingsPage.from(query: url.query))
   case "isla","open",.none: openIsland()
   default: break
   }
  }
 }
 private func previewUsageAlert(_ source:AlertSource) {
  approvals.show(UsageAlert.example(source));activity.previewNotification(source:source)
 }
 @objc func openRecordPlayer() { recordPlayer.show() }
 @objc private func toggleRecordDesktop() {
  preferences.value.recordDesktopEnabled.toggle()
 }
 @objc func openSettings() { showSettings() }
 @objc func quit() { NSApp.terminate(nil) }
 func showSettings(page: SettingsPage = .general) {
  if settings == nil {
   let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 640,height: 480), styleMask: [.titled,.closable], backing: .buffered, defer: false)
   window.title = "Ajustes de Isla"; window.isReleasedWhenClosed = false
   window.center(); settings = window
  }
  settings?.contentView = NSHostingView(rootView: SettingsView(calendar:calendar,music:music,usage:usage,activity:activity,screenshots:screenshots,lid:lid,updates:updates,store:preferences,page:page,previewApproval:{ [weak self] in self?.approvals.submit(ApprovalRequest(source:.claude,tool:"Bash",project:"Prueba",detail:"echo \"Es una prueba: no se ejecuta nada\""),reply:{ _ in }) },previewUsageAlert:{ [weak self] in self?.previewUsageAlert(.claude) }))
  NSApp.activate(ignoringOtherApps: true); settings?.makeKeyAndOrderFront(nil)
 }
}
