import AppKit
import Combine
import IslandCore
import os

/// Moves external monitors to a side of the MacBook screen (Ajustes del Sistema → Pantallas →
/// Disposición, in one click), remembers the side per monitor and restores it on reconnecting.
/// Public Quartz display configuration: no permissions needed.
@MainActor final class DisplayArrangementService: ObservableObject {
 static let shared=DisplayArrangementService()
 struct External: Identifiable, Equatable {
  let id:CGDirectDisplayID
  let name:String
  let key:String
  let side:DisplaySide
 }
 /// Empty without a built-in screen (lid closed) or without an external monitor.
 @Published private(set) var externals:[External]=[]
 private var known:Set<CGDirectDisplayID>=[]
 private var subscriptions=Set<AnyCancellable>()
 private static let storeKey="displaySides"
 private static let log=Logger(subsystem:"Isla",category:"DisplayArrangement")
 private var remembered:[String:DisplaySide] {
  get { (UserDefaults.standard.dictionary(forKey:Self.storeKey) as? [String:String] ?? [:]).compactMapValues(DisplaySide.init(rawValue:)) }
  set { UserDefaults.standard.set(newValue.mapValues(\.rawValue),forKey:Self.storeKey) }
 }

 private init() {
  NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)
   .debounce(for:.milliseconds(600),scheduler:RunLoop.main)
   .sink { [weak self] _ in Task { @MainActor in self?.screensChanged() } }.store(in:&subscriptions)
  refresh()
  known=Set(externals.map(\.id))
 }

 func place(_ id:CGDirectDisplayID,on side:DisplaySide) {
  Self.log.notice("place requested: display \(id) \(side.rawValue)")
  guard let builtIn=Self.builtIn() else { return }
  let displays=Self.activeDisplays()
  guard let origins=DisplayArrangement.origins(placing:id,on:side,of:builtIn,in:displays) else { return }
  let changes=displays.compactMap { d in origins[d.id].flatMap { $0 == d.bounds.origin ? nil : (d.id,$0) } }
  let key=externals.first(where:{ $0.id == id })?.key ?? Self.key(for:id)
  guard !changes.isEmpty else { if let key { remembered[key]=side }; return }
  var config:CGDisplayConfigRef?
  let begin=CGBeginDisplayConfiguration(&config)
  guard begin == .success,let config else { Self.log.error("begin failed: \(begin.rawValue)"); return }
  // No CGConfigureDisplayFadeEffect: with it macOS refuses to complete (kCGErrorNotImplemented, 1006).
  for (display,origin) in changes {
   let result=CGConfigureDisplayOrigin(config,display,Int32(origin.x),Int32(origin.y))
   if result != .success { Self.log.error("origin \(display) failed: \(result.rawValue)") }
  }
  let complete=CGCompleteDisplayConfiguration(config,.permanently)
  if complete == .success { Self.log.notice("display \(id) placed \(side.rawValue)"); if let key { remembered[key]=side } }
  else { Self.log.error("complete failed: \(complete.rawValue)"); CGCancelDisplayConfiguration(config) }
  refresh()
 }

 private func screensChanged() {
  let before=known
  refresh()
  known=Set(externals.map(\.id))
  var memory=remembered
  for display in externals {
   if before.contains(display.id) {
    // Moved in Ajustes del Sistema while connected: follow it, so reconnecting doesn't undo it.
    if memory[display.key] != nil,memory[display.key] != display.side { memory[display.key]=display.side }
   } else if let side=DisplayArrangement.sideToRestore(remembered:memory[display.key],current:display.side) {
    place(display.id,on:side)
   }
  }
  if memory != remembered { remembered=memory }
 }

 private func refresh() {
  guard let builtIn=Self.builtIn() else { externals=[]; return }
  let anchor=CGDisplayBounds(builtIn)
  let names=Dictionary(NSScreen.screens.compactMap { s in (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { ($0.uint32Value,s.localizedName) } },uniquingKeysWith:{ a,_ in a })
  let list=Self.activeDisplays().filter { $0.id != builtIn }.map { d in
   External(id:d.id,name:names[d.id] ?? "Monitor",key:Self.key(for:d.id) ?? "\(d.id)",side:DisplayArrangement.side(of:d.bounds,relativeTo:anchor))
  }
  if list != externals { externals=list }
 }

 /// Active displays that show their own picture (a mirror copies another one and has no place).
 private static func activeDisplays() -> [ArrangedDisplay] {
  var count:UInt32=0
  guard CGGetActiveDisplayList(0,nil,&count) == .success,count > 0 else { return [] }
  var ids=[CGDirectDisplayID](repeating:0,count:Int(count))
  guard CGGetActiveDisplayList(count,&ids,&count) == .success else { return [] }
  return ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
   .map { ArrangedDisplay(id:$0,bounds:CGDisplayBounds($0),isMain:CGDisplayIsMain($0) != 0) }
 }
 private static func builtIn() -> CGDirectDisplayID? { activeDisplays().first { CGDisplayIsBuiltin($0.id) != 0 }?.id }
 /// Stable across reconnections and ports, unlike the display id.
 private static func key(for id:CGDirectDisplayID) -> String? {
  let vendor=CGDisplayVendorNumber(id),model=CGDisplayModelNumber(id),serial=CGDisplaySerialNumber(id)
  guard vendor != 0 || model != 0 else { return nil }
  return "\(vendor)-\(model)-\(serial)"
 }
}
