import XCTest
import IslandCore
@testable import Isla

@MainActor final class CompletionNotificationTests:XCTestCase {
 func testCompletionSignalsSoundAndRailWhileKeepingVisualNotice() {
 var sounds=0;var records=0
 let service=CodexActivityService(playSound:{sounds += 1})
 service.onCompletion={_ in records += 1}
 let event=TurnCompletion(sessionID:"test",turnID:"one",timestamp:Date())
 service.announce(event)
 XCTAssertEqual(sounds,1);XCTAssertEqual(records,1)
 XCTAssertNotNil(service.completionPulse);XCTAssertEqual(service.latest,event)
 }
 func testMoonKeepsNoticeButSuppressesSoundAndRail() {
 var sounds=0
 let service=CodexActivityService(playSound:{sounds += 1})
 service.soundEnabled=false;service.completionHighlightEnabled=false
 let event=TurnCompletion(sessionID:"test",turnID:"one",timestamp:Date())
 service.announce(event)
 XCTAssertEqual(sounds,0);XCTAssertNil(service.completionPulse)
 XCTAssertEqual(service.latest,event)
 }
 func testNoAlertsStillRecordsCompletionWithoutNoticeSoundOrRail() {
 var records=0
 let service=CodexActivityService(playSound:{XCTFail("Silent mode")})
 service.soundEnabled=false;service.completionHighlightEnabled=false;service.completionNoticeEnabled=false
 service.onCompletion={_ in records += 1}
 service.announce(TurnCompletion(sessionID:"test",turnID:"silent",timestamp:Date()))
 XCTAssertEqual(records,1);XCTAssertNil(service.latest);XCTAssertNil(service.completionPulse)
 }
 func testPreviewCreatesFreshPulseWithoutAddingHistoryOrCompletion() {
 let service=CodexActivityService(playSound:{})
 service.onCompletion={_ in XCTFail("Preview must not add history")}
 service.previewNotification();let first=service.completionPulse
 service.previewNotification()
 XCTAssertNotNil(first);XCTAssertNotEqual(first,service.completionPulse)
 XCTAssertNil(service.latest)
 }
 func testAlertsFromTwoAIsAreBothShown() async throws {
 var sounds=0
 let service=CodexActivityService(alertTime:.milliseconds(60),playSound:{sounds += 1})
 let claude=TurnCompletion(sessionID:"a",turnID:"1",timestamp:Date(),source:.claude)
 let codex=TurnCompletion(sessionID:"b",turnID:"2",timestamp:Date())
 service.announce(claude);service.announce(codex)
 XCTAssertEqual(service.completionSource,.claude);XCTAssertEqual(service.latest,claude);XCTAssertEqual(sounds,1)
 for _ in 0..<200 where service.completionSource != .codex { try await Task.sleep(for:.milliseconds(10)) }
 XCTAssertEqual(service.completionSource,.codex);XCTAssertEqual(service.latest,codex);XCTAssertEqual(sounds,2)
 }
 func testWaitingAlertIsDroppedIfTheUserWentToThatApp() async throws {
 var sounds=0
 let service=CodexActivityService(alertTime:.milliseconds(40),playSound:{sounds += 1})
 service.notify(.claude);service.notify(.codex)
 service.isInFront={ $0 == .codex }
 try await Task.sleep(for:.milliseconds(300))
 XCTAssertEqual(sounds,1)
 service.notify(.antigravity)
 XCTAssertEqual(sounds,2)
 }
 func testResumedCodexChatOnlyReportsTheNewTurn() async throws {
 let root=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString),folder=root.appending(path:"sessions")
 try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
 defer { try? FileManager.default.removeItem(at:root) }
 let reader=CodexSessionReader(roots:[root],discoveryInterval:0)
 _=await reader.scan()
 let format=ISO8601DateFormatter();format.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
 func turn(_ id:String,_ date:Date) -> String { ["task_started","task_complete"].map { "{\"timestamp\":\"\(format.string(from:date))\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\($0)\",\"turn_id\":\"\(id)\"}}\n" }.joined() }
 let meta="{\"type\":\"session_meta\",\"payload\":{\"id\":\"s\",\"source\":\"vscode\"}}\n"
 try Data((meta+turn("old",Date().addingTimeInterval(-86400*6))+turn("new",Date().addingTimeInterval(1))).utf8).write(to:folder.appending(path:"rollout.jsonl"))
 try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(1)],ofItemAtPath:folder.appending(path:"rollout.jsonl").path)
 var tracker=CodexTurnTracker()
 let scan=await reader.scan()
 tracker.seed(scan.seed)
 XCTAssertEqual(scan.events.compactMap { tracker.consume($0)?.turnID },["new"])
 }
 func testChatGPTNotificationsAlertOncePerChat() {
 var sounds=0
 let service=CodexActivityService(alertTime:.milliseconds(1),playSound:{sounds += 1})
 let start=Date()
 service.chatNotified(now:start);service.chatNotified(now:start.addingTimeInterval(3.5))
 service.announce(TurnCompletion(sessionID:"a",turnID:"1",timestamp:start))
 XCTAssertEqual(sounds,1);XCTAssertNotNil(service.latest)
 service.chatNotified(now:Date().addingTimeInterval(11))
 XCTAssertEqual(sounds,2)
 }
 func testChatGPTInFrontStaysSilentEvenForTheSecondNotification() {
 let service=CodexActivityService(playSound:{XCTFail("in front")})
 var front=true
 service.isInFront={ $0 == .codex && front }
 service.chatNotified()
 front=false
 service.chatNotified(now:Date().addingTimeInterval(3))
 XCTAssertNil(service.completionPulse)
 }
 func testOnlyDeliveredNotificationsCount() {
 XCTAssertTrue(ChatGPTNotificationWatcher.isDelivery(#"2026-11-30 11:44:14.426 Df usernoted[960:137f8bf] [com.apple.unc:application] Delivering <NotificationRecord app:"com.openai.codex" ident:"DC67-772A""#))
 XCTAssertFalse(ChatGPTNotificationWatcher.isDelivery(#"Filtering the log data using "Delivering <NotificationRecord app:"com.openai.codex"""#))
 XCTAssertFalse(ChatGPTNotificationWatcher.isDelivery(#"2026-11-30 11:44:14.426 Delivering <NotificationRecord app:"com.apple.mail""#))
 }
 func testReaderReportsDeliveriesAndLeavesNoProcessBehind() async throws {
 let mark="isla-test-\(UUID().uuidString)"
 let line=#"2026-11-30 11:44:14 Delivering <NotificationRecord app:"com.openai.codex" x"#
 let watcher=ChatGPTNotificationWatcher(command:["/bin/sh","-c","echo \"$1\"; exec /bin/sleep 60 # \(mark)","sh",line],isAppRunning:{ true })
 var seen=0
 watcher.onNotification={ seen += 1 }
 watcher.enabled=true
 for _ in 0..<300 where seen == 0 { try await Task.sleep(for:.milliseconds(10)) }
 XCTAssertEqual(seen,1)
 let children=Process(),pipe=Pipe()
 children.executableURL=URL(fileURLWithPath:"/usr/bin/pgrep");children.arguments=["-f",mark];children.standardOutput=pipe
 try children.run();children.waitUntilExit()
 let ids=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).split(separator:"\n").compactMap { pid_t($0) }
 XCTAssertFalse(ids.isEmpty)
 watcher.enabled=false
 for _ in 0..<300 where ids.contains(where:{ kill($0,0) == 0 }) { try await Task.sleep(for:.milliseconds(10)) }
 XCTAssertFalse(ids.contains { kill($0,0) == 0 })
 }
}
