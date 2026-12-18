import Foundation
import CoreGraphics

/// Which edge of the MacBook screen the pointer crosses to reach an external display.
public enum DisplaySide: String, Codable, CaseIterable, Sendable {
 case left, above, below, right
 public var title:String {
  switch self { case .left: "A la izquierda"; case .right: "A la derecha"; case .above: "Arriba"; case .below: "Abajo" }
 }
 public var symbol:String {
  switch self { case .left: "arrow.left"; case .right: "arrow.right"; case .above: "arrow.up"; case .below: "arrow.down" }
 }
}

/// One active display in global display coordinates (Quartz: origin top-left, y grows down,
/// the main display — the one with the menu bar — sits at 0,0).
public struct ArrangedDisplay: Equatable, Sendable {
 public var id:UInt32
 public var bounds:CGRect
 public var isMain:Bool
 public init(id:UInt32,bounds:CGRect,isMain:Bool) { self.id=id; self.bounds=bounds; self.isMain=isMain }
}

public enum DisplayArrangement {
 /// The side of `anchor` that `display` lies on: the direction in which it is farthest apart.
 public static func side(of display:CGRect,relativeTo anchor:CGRect) -> DisplaySide {
  let gaps:[(DisplaySide,CGFloat)]=[
   (.left,anchor.minX-display.maxX),(.right,display.minX-anchor.maxX),
   (.above,anchor.minY-display.maxY),(.below,display.minY-anchor.maxY)]
  return gaps.max { $0.1 < $1.1 }!.0
 }

 /// New origins for every display after moving `target` against `side` of `anchor`, centred along
 /// the shared edge. Displays in the way are jumped over, and everything is shifted so the main
 /// display stays at 0,0. Nil when either id is missing or they are the same display.
 public static func origins(placing target:UInt32,on side:DisplaySide,of anchor:UInt32,in displays:[ArrangedDisplay]) -> [UInt32:CGPoint]? {
  guard target != anchor,let a=displays.first(where:{ $0.id == anchor })?.bounds,
        let t=displays.first(where:{ $0.id == target })?.bounds else { return nil }
  let size=t.size
  var origin:CGPoint
  switch side {
  case .left: origin=CGPoint(x:a.minX-size.width,y:a.midY-size.height/2)
  case .right: origin=CGPoint(x:a.maxX,y:a.midY-size.height/2)
  case .above: origin=CGPoint(x:a.midX-size.width/2,y:a.minY-size.height)
  case .below: origin=CGPoint(x:a.midX-size.width/2,y:a.maxY)
  }
  origin=CGPoint(x:origin.x.rounded(),y:origin.y.rounded())
  let others=displays.filter { $0.id != target && $0.id != anchor }.map(\.bounds)
  // Each jump moves strictly outward, so this ends within one pass per display.
  for _ in 0...others.count {
   let proposed=CGRect(origin:origin,size:size)
   guard let blocker=others.first(where:{ overlaps($0,proposed) }) else { break }
   switch side {
   case .left: origin.x=blocker.minX-size.width
   case .right: origin.x=blocker.maxX
   case .above: origin.y=blocker.minY-size.height
   case .below: origin.y=blocker.maxY
   }
  }
  var result=Dictionary(uniqueKeysWithValues:displays.map { ($0.id,$0.bounds.origin) })
  result[target]=origin
  if let main=displays.first(where:\.isMain),let mainOrigin=result[main.id],mainOrigin != .zero {
   for (id,point) in result { result[id]=CGPoint(x:point.x-mainOrigin.x,y:point.y-mainOrigin.y) }
  }
  return result
 }

 /// Sharing only an edge is not overlapping.
 static func overlaps(_ a:CGRect,_ b:CGRect) -> Bool {
  a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
 }

 /// On (re)connecting a display, the side to restore, or nil when it is already there or unknown.
 public static func sideToRestore(remembered:DisplaySide?,current:DisplaySide) -> DisplaySide? {
  guard let remembered,remembered != current else { return nil }
  return remembered
 }
}
