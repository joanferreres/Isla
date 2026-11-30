import SwiftUI
import IslandCore
@MainActor final class CodexActivityService:ObservableObject {
 @Published var activeCount=0
 @Published var latest:TurnCompletion?
 @Published var completionPulse:UUID?
 /// Whose turn triggered the current pulse (drives the alert colour).
 @Published var completionSource:AlertSource = .codex
 @Published var enabled=false
 @Published var foundSessions=0
 var tracker=CodexTurnTracker()
 let reader=CodexSessionReader()
 let claudeReader=ClaudeSessionReader()
 let antigravityReader=AntigravitySessionReader()
 var watchesCodex=true
 var watchesClaude=false
 var watchesAntigravity=false
 var timer:Timer?
 var refreshing=false
 var generation=0
 var onCompletion:((TurnCompletion) -> Void)?
 var onQuestion:((AgentQuestion) -> Void)?
 /// True when another alert has just covered this turn.
 var alreadyAnnounced:((TurnCompletion) -> Bool)?
 /// True while the user is looking at that AI's app: it needs no alert.
 var isInFront:(AlertSource) -> Bool={ _ in false }
 var soundEnabled=true
 var completionHighlightEnabled=true
 var completionNoticeEnabled=true
 private let playSound:() -> Void
 /// How long an alert has the notch to itself before another AI's is shown.
 private let alertTime:Duration
 private var showing:AlertSource?
 private var waiting:[(source:AlertSource,completion:TurnCompletion?)]=[]
 private var alertTask:Task<Void,Never>?
 init(alertTime:Duration = .seconds(4),playSound:@escaping () -> Void={(NSSound(named:"Glass")?.copy() as? NSSound)?.play()}) { self.alertTime=alertTime;self.playSound=playSound }
 /// ChatGPT repeats itself (a push, then its own notification) and also notifies local tasks: one alert for all.
 private static let sameChat:TimeInterval=10
 private var codexAlertAt=Date.distantPast
 private var chatAlertAt=Date.distantPast
 /// ChatGPT has just posted a notification.
 func chatNotified(now:Date=Date()) {
 guard now.timeIntervalSince(codexAlertAt) > Self.sameChat else { return }
 codexAlertAt=now
 guard !isInFront(.codex) else { return }
 chatAlertAt=now
 notify(.codex)
 }
 /// Alerts from different AIs take turns: shown at once, the second one would erase the first.
 func notify(_ source:AlertSource,completion:TurnCompletion?=nil) {
 guard showing == nil || (showing == source && waiting.isEmpty) else {
 if let index=waiting.firstIndex(where:{ $0.source == source }) { if completion != nil { waiting[index].completion=completion } }
 else { waiting.append((source,completion)) }
 return
 }
 show(source,completion)
 }
 private func show(_ source:AlertSource,_ completion:TurnCompletion?) {
 showing=source
 if let completion { showNotice(completion) }
 previewNotification(source:source)
 alertTask?.cancel()
 let alertTime=alertTime
 alertTask=Task { [weak self] in
 do { try await Task.sleep(for:alertTime) } catch { return }
 guard let self else { return }
 self.showing=nil
 while !self.waiting.isEmpty {
 let next=self.waiting.removeFirst()
 if !self.isInFront(next.source) { self.show(next.source,next.completion);return }
 }
 }
 }
 private func showNotice(_ completion:TurnCompletion) {
 guard completionNoticeEnabled else { return }
 latest=completion
 Task { try? await Task.sleep(for:.seconds(5));if latest == completion { latest=nil } }
 }
 func previewNotification(source:AlertSource = .codex) {
 completionSource=source
 if completionHighlightEnabled { completionPulse=UUID() }
 if soundEnabled { playSound() }
 }
 func announce(_ completion:TurnCompletion) {
 onCompletion?(completion)
 let announced=alreadyAnnounced?(completion) == true,source=completion.source ?? .codex
 let chatAlerted=source == .codex && Date().timeIntervalSince(chatAlertAt) <= Self.sameChat
 if source == .codex { codexAlertAt=Date() }
 guard !isInFront(source) else { return }
 if announced || chatAlerted { showNotice(completion) } else { notify(source,completion:completion) }
 }
 func connect() { guard !enabled else { return };enabled=true;generation += 1;timer=Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in Task { @MainActor in await self?.refresh() } };timer?.tolerance=0.4;Task { await refresh() } }
 func pauseForSleep() { enabled=false;generation += 1;timer?.invalidate();timer=nil }
 func disconnect() { enabled=false;generation += 1;timer?.invalidate();timer=nil;tracker=CodexTurnTracker();activeCount=0;latest=nil;Task { await reader.reset();await claudeReader.reset();await antigravityReader.reset() } }
 func refresh() async {
 guard enabled,!refreshing else { return };refreshing=true;defer { refreshing=false };let g=generation
 if watchesClaude {
 let finished=await claudeReader.scan();guard enabled,g == generation else { return }
 // Before the end of the turn, so that one does not alert again.
 if let question=await claudeReader.takeQuestions().last { onQuestion?(question) }
 guard enabled,g == generation else { return }
 for completion in finished { announce(completion) }
 }
 if watchesAntigravity {
 let finished=await antigravityReader.scan();guard enabled,g == generation else { return }
 for completion in finished { announce(completion) }
 }
 guard watchesCodex else { return }
 let result=await reader.scan();guard enabled,g == generation else { return }
 tracker.seed(result.seed);if foundSessions != result.found { foundSessions=result.found }
 for event in result.events { if let completion=tracker.consume(event) { announce(completion) } }
 if activeCount != tracker.active.count { activeCount=tracker.active.count }
 }
 func open(_ source:AlertSource) {
 let ids=source.bundleIDs
 let bundle=ids.first { !NSRunningApplication.runningApplications(withBundleIdentifier:$0).isEmpty } ?? ids.first { NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0) != nil } ?? ids[0]
 if let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) { NSWorkspace.shared.open(url) }
 }
 func openCodex() { if let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.openai.codex") { NSWorkspace.shared.open(url) } }
}
