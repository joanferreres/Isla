import XCTest
@testable import IslandCore
final class DisplayArrangementTests: XCTestCase {
 // MacBook 1512×982 (main) and a 2560×1440 monitor on its right, top-aligned.
 let mac=ArrangedDisplay(id:1,bounds:CGRect(x:0,y:0,width:1512,height:982),isMain:true)
 let monitor=ArrangedDisplay(id:2,bounds:CGRect(x:1512,y:0,width:2560,height:1440),isMain:false)

 func testSideDetection() {
  let m=mac.bounds
  XCTAssertEqual(DisplayArrangement.side(of:monitor.bounds,relativeTo:m),.right)
  XCTAssertEqual(DisplayArrangement.side(of:CGRect(x:-1920,y:200,width:1920,height:1080),relativeTo:m),.left)
  XCTAssertEqual(DisplayArrangement.side(of:CGRect(x:-500,y:-1440,width:2560,height:1440),relativeTo:m),.above)
  XCTAssertEqual(DisplayArrangement.side(of:CGRect(x:0,y:982,width:1920,height:1080),relativeTo:m),.below)
  // Touching only at a corner, the farther direction wins.
  XCTAssertEqual(DisplayArrangement.side(of:CGRect(x:1512,y:-1500,width:300,height:1440),relativeTo:m),.above)
 }

 func testPlacesCentredOnEachSide() throws {
  let all=[mac,monitor]
  let above=try XCTUnwrap(DisplayArrangement.origins(placing:2,on:.above,of:1,in:all))
  XCTAssertEqual(above[2],CGPoint(x:-524,y:-1440))
  XCTAssertEqual(above[1],.zero)
  let below=try XCTUnwrap(DisplayArrangement.origins(placing:2,on:.below,of:1,in:all))
  XCTAssertEqual(below[2],CGPoint(x:-524,y:982))
  let left=try XCTUnwrap(DisplayArrangement.origins(placing:2,on:.left,of:1,in:all))
  XCTAssertEqual(left[2],CGPoint(x:-2560,y:-229))
  let right=try XCTUnwrap(DisplayArrangement.origins(placing:2,on:.right,of:1,in:all))
  XCTAssertEqual(right[2],CGPoint(x:1512,y:-229))
  for o in [above,below,left,right] {
   let placed=CGRect(origin:o[2]!,size:monitor.bounds.size)
   XCTAssertFalse(DisplayArrangement.overlaps(placed,mac.bounds))
  }
  XCTAssertEqual(DisplayArrangement.side(of:CGRect(origin:left[2]!,size:monitor.bounds.size),relativeTo:mac.bounds),.left)
 }

 func testMainExternalStaysAtOriginAndTheMacMoves() throws {
  // Menu bar on the monitor: it is the one fixed at 0,0.
  let monitorMain=ArrangedDisplay(id:2,bounds:CGRect(x:0,y:0,width:2560,height:1440),isMain:true)
  let macSecond=ArrangedDisplay(id:1,bounds:CGRect(x:2560,y:458,width:1512,height:982),isMain:false)
  let o=try XCTUnwrap(DisplayArrangement.origins(placing:2,on:.above,of:1,in:[monitorMain,macSecond]))
  XCTAssertEqual(o[2],.zero)
  // MacBook ends up below the monitor, centred.
  XCTAssertEqual(o[1],CGPoint(x:524,y:1440))
  let mac=CGRect(origin:o[1]!,size:macSecond.bounds.size),mon=CGRect(origin:o[2]!,size:monitorMain.bounds.size)
  XCTAssertEqual(DisplayArrangement.side(of:mon,relativeTo:mac),.above)
 }

 func testJumpsOverAnotherMonitorOnTheSameSide() throws {
  let second=ArrangedDisplay(id:3,bounds:CGRect(x:1512,y:-49,width:1920,height:1080),isMain:false)
  let first=ArrangedDisplay(id:2,bounds:CGRect(x:-2560,y:0,width:2560,height:1440),isMain:false)
  let o=try XCTUnwrap(DisplayArrangement.origins(placing:2,on:.right,of:1,in:[mac,first,second]))
  XCTAssertEqual(o[2],CGPoint(x:1512+1920,y:-229))
  XCTAssertEqual(o[3],second.bounds.origin)
  let placed=CGRect(origin:o[2]!,size:first.bounds.size)
  XCTAssertFalse(DisplayArrangement.overlaps(placed,second.bounds))
 }

 func testRejectsUnknownOrSameDisplay() {
  XCTAssertNil(DisplayArrangement.origins(placing:1,on:.left,of:1,in:[mac,monitor]))
  XCTAssertNil(DisplayArrangement.origins(placing:9,on:.left,of:1,in:[mac,monitor]))
 }

 func testRestoresOnlyWhenRememberedAndDifferent() {
  XCTAssertNil(DisplayArrangement.sideToRestore(remembered:nil,current:.right))
  XCTAssertNil(DisplayArrangement.sideToRestore(remembered:.right,current:.right))
  XCTAssertEqual(DisplayArrangement.sideToRestore(remembered:.above,current:.right),.above)
 }

 func testEdgeContactIsNotOverlap() {
  XCTAssertFalse(DisplayArrangement.overlaps(mac.bounds,monitor.bounds))
  XCTAssertTrue(DisplayArrangement.overlaps(mac.bounds,CGRect(x:1500,y:0,width:100,height:100)))
 }
}
