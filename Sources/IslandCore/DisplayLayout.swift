import Foundation
import CoreGraphics
public struct DisplayMetrics: Equatable {
 public var id: UInt32
 public var frame: CGRect
 public var notchWidth: CGFloat
 public var headerHeight: CGFloat
 public var builtIn: Bool
 public init(id: UInt32, frame: CGRect, notchWidth: CGFloat, headerHeight: CGFloat, builtIn: Bool) { self.id=id; self.frame=frame; self.notchWidth=notchWidth; self.headerHeight=headerHeight; self.builtIn=builtIn }
}
public struct IslandLayout {
 public let metrics: DisplayMetrics
 public let openSize: CGSize
 public func compactSize(sideWidth:CGFloat) -> CGSize { CGSize(width:min(metrics.frame.width,metrics.notchWidth+2*max(0,sideWidth)),height:metrics.headerHeight) }
 public var containerFrame: CGRect { CGRect(x:metrics.frame.midX-openSize.width/2-20,y:metrics.frame.maxY-openSize.height-20,width:openSize.width+40,height:openSize.height+20) }
 public init(metrics:DisplayMetrics,expandedWidth:CGFloat,expandedHeight:CGFloat) { self.metrics=metrics; openSize=CGSize(width:min(metrics.frame.width,max(240,expandedWidth)),height:min(metrics.frame.height,expandedHeight)) }
 public func windowFrame(expanded:Bool,sideWidth:CGFloat) -> CGRect {
 if expanded { return containerFrame }
 let visible=visibleFrame(expanded:false,sideWidth:sideWidth)
 // Leave transparent room for the completion outline, outside the click area.
 return CGRect(x:visible.minX,y:visible.minY-8,width:visible.width,height:visible.height+8)
 }
 public func containsHover(_ point:CGPoint,expanded:Bool,sideWidth:CGFloat) -> Bool {
 contains(point,in:visibleFrame(expanded:expanded,sideWidth:sideWidth))
 }
 public func containsCompactClick(_ point:CGPoint) -> Bool {
 contains(point,in:visibleFrame(expanded:false,sideWidth:0))
 }
 private func contains(_ point:CGPoint,in frame:CGRect) -> Bool {
 // The cursor reaches maxY at the screen edge; CGRect.contains excludes that edge.
 return point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
 }
 // Recover clicks taken by the system menu bar only inside the physical camera housing.
 public func containsGlobalActivation(_ point:CGPoint,physicalNotch:Bool) -> Bool {
 physicalNotch && containsCompactClick(point)
 }
 public func visibleFrame(expanded:Bool,sideWidth:CGFloat=36) -> CGRect { let size=expanded ? openSize : compactSize(sideWidth:sideWidth); return CGRect(x:metrics.frame.midX-size.width/2,y:metrics.frame.maxY-size.height,width:size.width,height:size.height) }
}
/// Screens without a camera notch get a drawn one. Resting with nothing to show it is hidden, so
/// it covers none of the menu bar; it grows out of the top edge under the pointer or for an alert.
public enum VirtualNotch {
 public static let width:CGFloat=180
 /// Where the hidden notch grows from.
 public static let handle=CGSize(width:120,height:8)
 /// The menu bar's height, or a usual one when the screen has none (full screen, no Spaces menu bar).
 public static func height(menuBar:CGFloat) -> CGFloat { menuBar >= 20 ? min(38,menuBar) : 28 }
 public static func showsHandle(physicalNotch:Bool,expanded:Bool,sideWidth:CGFloat,peeking:Bool) -> Bool {
 !physicalNotch && !expanded && sideWidth == 0 && !peeking
 }
}
/// The one thing worth reading on a drawn notch when it appears, most urgent first; nil leaves it empty.
public enum NotchTabInfo: Equatable, Sendable {
 case working(String)
 case event(title:String,start:Date,ongoing:Bool)
 case limit(name:String,percent:Int)
 public static func pick(now:Date,working:String?,events:[CalendarEvent],usage:[(name:String,percent:Double)]) -> NotchTabInfo? {
 if let working { return .working(working) }
 let soon=events.filter { !$0.allDay && $0.end > now && $0.start < now.addingTimeInterval(2*3600) }.min { $0.start < $1.start }
 if let soon { return .event(title:soon.title,start:soon.start,ongoing:soon.start <= now) }
 if let top=usage.filter({ $0.percent.isFinite && $0.percent >= 80 }).max(by:{ $0.percent < $1.percent }) { return .limit(name:top.name,percent:Int(min(100,top.percent))) }
 return nil
 }
}
