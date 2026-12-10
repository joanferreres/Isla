import XCTest
@testable import IslandCore
final class DisplayLayoutTests: XCTestCase {
 func testHoverStaysWithinTheVisibleNotchAndMediaWings() {
 let layout=IslandLayout(metrics:DisplayMetrics(id:1,frame:CGRect(x:0,y:0,width:1800,height:1169),notchWidth:220,headerHeight:38,builtIn:true),expandedWidth:600,expandedHeight:260)
 XCTAssertTrue(layout.containsHover(CGPoint(x:900,y:1169),expanded:false,sideWidth:0))
 XCTAssertFalse(layout.containsHover(CGPoint(x:900,y:1127),expanded:false,sideWidth:0))
 XCTAssertFalse(layout.containsHover(CGPoint(x:775,y:1150),expanded:false,sideWidth:0))
 XCTAssertTrue(layout.containsHover(CGPoint(x:775,y:1150),expanded:false,sideWidth:36))
 XCTAssertFalse(layout.containsHover(CGPoint(x:600,y:1150),expanded:false,sideWidth:0))
 XCTAssertEqual(layout.visibleFrame(expanded:false,sideWidth:0).width,220)
 }
 func testExternalHoverUsesItsOwnScreenOrigin() {
 let layout=IslandLayout(metrics:DisplayMetrics(id:2,frame:CGRect(x:1800,y:89,width:1920,height:1080),notchWidth:156,headerHeight:28,builtIn:false),expandedWidth:600,expandedHeight:260)
 XCTAssertTrue(layout.containsHover(CGPoint(x:2760,y:1169),expanded:false,sideWidth:0))
 XCTAssertFalse(layout.containsHover(CGPoint(x:900,y:1169),expanded:false,sideWidth:0))
 }

 func testNegativeOriginAndFixedContainer() {
 let metrics = DisplayMetrics(id:2,frame:CGRect(x:-1440,y:0,width:1440,height:900),notchWidth:196,headerHeight:28,builtIn:false)
 let layout = IslandLayout(metrics:metrics,expandedWidth:600,expandedHeight:340)
 XCTAssertEqual(layout.containerFrame.midX,-720)
 XCTAssertEqual(layout.visibleFrame(expanded:false).maxY,900)
 XCTAssertEqual(layout.visibleFrame(expanded:true).maxY,900)
 XCTAssertTrue(layout.containerFrame.contains(layout.visibleFrame(expanded:true)))
 }
 func testOldPreferencesMigrate() throws {
 let data = Data(#"{"hoverEnabled":true,"reduceMotion":false,"expandedWidth":640}"#.utf8)
 let value = try JSONDecoder().decode(Preferences.self,from:data)
 XCTAssertEqual(value.expandedWidth,640); XCTAssertTrue(value.showOnAllDisplays); XCTAssertFalse(value.lidEffectEnabled)
 }
 func testNarrowDisplayClamps() {
 let metrics = DisplayMetrics(id:3,frame:CGRect(x:0,y:100,width:400,height:600),notchWidth:196,headerHeight:28,builtIn:false)
 let layout = IslandLayout(metrics:metrics,expandedWidth:800,expandedHeight:340)
 XCTAssertLessThanOrEqual(layout.openSize.width,400)
 }
}
final class VirtualNotchTests: XCTestCase {
 func testDrawnNotchRestsAsATabOnlyWhenNothingIsShown() {
 XCTAssertTrue(VirtualNotch.showsHandle(physicalNotch:false,expanded:false,sideWidth:0,peeking:false))
 XCTAssertFalse(VirtualNotch.showsHandle(physicalNotch:true,expanded:false,sideWidth:0,peeking:false))
 XCTAssertFalse(VirtualNotch.showsHandle(physicalNotch:false,expanded:false,sideWidth:0,peeking:true))
 XCTAssertFalse(VirtualNotch.showsHandle(physicalNotch:false,expanded:false,sideWidth:36,peeking:false))
 XCTAssertFalse(VirtualNotch.showsHandle(physicalNotch:false,expanded:true,sideWidth:0,peeking:false))
 }
 func testDrawnNotchMatchesTheMenuBar() {
 XCTAssertEqual(VirtualNotch.height(menuBar:24),24)
 XCTAssertEqual(VirtualNotch.height(menuBar:0),28)
 XCTAssertEqual(VirtualNotch.height(menuBar:60),38)
 }
}
final class NotchTabInfoTests: XCTestCase {
 let now=Date(timeIntervalSince1970:1_800_000_000)
 func event(_ minutes:Double,_ title:String,allDay:Bool=false) -> CalendarEvent {
 CalendarEvent(id:title,title:title,start:now.addingTimeInterval(minutes*60),end:now.addingTimeInterval(minutes*60+1800),allDay:allDay,calendarID:"c")
 }
 func testMostUrgentFirst() {
 let events=[event(90,"Dentista"),event(20,"Reunión"),event(-10,"Pasado largo",allDay:true)]
 XCTAssertEqual(NotchTabInfo.pick(now:now,working:"Codex",events:events,usage:[("Claude",95)]),.working("Codex"))
 XCTAssertEqual(NotchTabInfo.pick(now:now,working:nil,events:events,usage:[("Claude",95)]),.event(title:"Reunión",start:now.addingTimeInterval(1200),ongoing:false))
 XCTAssertEqual(NotchTabInfo.pick(now:now,working:nil,events:[event(-10,"Clase")],usage:[]),.event(title:"Clase",start:now.addingTimeInterval(-600),ongoing:true))
 XCTAssertEqual(NotchTabInfo.pick(now:now,working:nil,events:[event(200,"Mañana")],usage:[("Claude",79),("Codex",86.4)]),.limit(name:"Codex",percent:86))
 XCTAssertNil(NotchTabInfo.pick(now:now,working:nil,events:[event(-45,"Acabado"),event(5,"Todo el día",allDay:true)],usage:[("Claude",.nan)]))
 }
}
