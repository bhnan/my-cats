// Opt-in test driver. Build the App with MYCATS_HANDLING_DRIVER=1 and start it
// with --test-icon-safety-file <MYCATS_INPUT_DIR>/safety-icons.json. The file
// is refreshed by Sense after a no-prompt Finder permission check. Set
// MYCATS_SAFE_AREA to [x,y,width,height] in primary-screen CG points. Every
// synthetic pointer event rechecks lock state, all windows, visibleFrame,
// and fresh desktop icon geometry. Recording requires a separate safe rect.
// Run --selftest to validate synthetic geometry without posting input.
import AppKit
import CoreGraphics
import Foundation
import IOKit
import Darwin

// Used only by the opt-in mouse-testing tool. Never requests input privileges.
struct InputSafetySnapshot {
 struct Window {
  let id: UInt32; let owner: String; let bundle: String?; let layer: Int; let frame: CGRect
  let onscreen: Bool; let alpha: Double
  init(id: UInt32, owner: String, bundle: String?, layer: Int, frame: CGRect,
       onscreen: Bool = true, alpha: Double = 1) {
   self.id = id; self.owner = owner; self.bundle = bundle; self.layer = layer; self.frame = frame
   self.onscreen = onscreen; self.alpha = alpha
  }
 }
 let screen: CGRect, visible: CGRect, icons: [CGRect], windows: [Window]
 let iconMargin: CGFloat
 var notificationZone: CGRect {
  CGRect(x: visible.maxX - 420, y: visible.minY, width: 420, height: 200)
 }
 func exempt(_ w: Window) -> String? {
  if !w.onscreen { return "not_onscreen" }
  if w.alpha == 0 { return "alpha_zero" }
  if w.bundle == "local.mycats", w.layer == 25, w.frame.equalTo(screen) { return "project_app" }
  if w.bundle == "com.apple.dock", w.layer == 20, w.frame.equalTo(screen) { return "dock_fullscreen" }
  // Fail closed for negative-level app windows and widgets. Only known system
  // desktop surfaces qualify, and a nonnegative level never qualifies.
  let desktop = w.bundle == "com.apple.finder" || w.bundle == "com.apple.WindowManager"
    || w.bundle == "com.apple.dock" || w.owner == "Window Server"
  if w.layer < 0 && desktop { return "desktop_layer" }
  return nil
 }
 func reason(point: CGPoint) -> String? {
  guard visible.contains(point) else { return "outside_visible_frame" }
  if notificationZone.contains(point) { return "notification_zone" }
  if icons.contains(where: { $0.insetBy(dx: -iconMargin, dy: -iconMargin).contains(point) }) { return "desktop_icon_margin" }
  if let w = windows.first(where: { exempt($0) == nil && $0.frame.insetBy(dx: -iconMargin, dy: -iconMargin).contains(point) }) {
   return "window_owner=\(w.owner) layer=\(w.layer) window=\(w.id)"
  }
  return nil
 }
 func reason(rect: CGRect) -> String? {
  guard visible.contains(rect) else { return "capture_outside_visible_frame" }
  if notificationZone.intersects(rect) { return "capture_notification_zone" }
  if icons.contains(where: { $0.insetBy(dx: -iconMargin, dy: -iconMargin).intersects(rect) }) { return "capture_desktop_icon_margin" }
  if let w = windows.first(where: { exempt($0) == nil && $0.frame.insetBy(dx: -iconMargin, dy: -iconMargin).intersects(rect) }) {
   return "capture_window_owner=\(w.owner) layer=\(w.layer) window=\(w.id)"
  }
  return nil
 }
}
var safetyExceptionsLogged = Set<UInt32>()
func safetySnapshot() throws -> InputSafetySnapshot {
 guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
   (session["CGSSessionScreenIsLocked"] as? Bool) != true else {
  throw SafetyFailure.unavailable("session locked or unavailable")
 }
 guard let screen = NSScreen.screens.first,
  let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
 else { throw SafetyFailure.unavailable("screen unavailable") }
 let screenCG = CGDisplayBounds(display)
 let primaryHeight = screenCG.maxY
 let v = screen.visibleFrame
 let visibleCG = CGRect(x: v.minX, y: primaryHeight - v.maxY, width: v.width, height: v.height)
 guard let root = ProcessInfo.processInfo.environment["MYCATS_INPUT_DIR"], !root.isEmpty else {
  throw SafetyFailure.unavailable("MYCATS_INPUT_DIR is required")
 }
 let url = URL(fileURLWithPath: root).appendingPathComponent("safety-icons.json")
 guard let data = try? Data(contentsOf: url),
  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
  object["status"] as? String == "ok", let sampled = object["sampledAt"] as? Double,
  ProcessInfo.processInfo.systemUptime - sampled >= 0,
  ProcessInfo.processInfo.systemUptime - sampled <= 8,
  let list = object["icons"] as? [[String: Double]] else { throw SafetyFailure.unavailable("fresh Finder icon geometry unavailable") }
 var icons: [CGRect] = []
 for item in list {
  guard let x1 = item["minX"], let y1 = item["minY"], let x2 = item["maxX"], let y2 = item["maxY"], x2 >= x1, y2 >= y1 else { throw SafetyFailure.unavailable("invalid Finder icon geometry") }
  icons.append(CGRect(x: x1, y: primaryHeight - y2, width: x2 - x1, height: y2 - y1))
 }
 guard let raw = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { throw SafetyFailure.unavailable("window list unavailable") }
 var windows: [InputSafetySnapshot.Window] = []
 for w in raw {
  guard let owner = w[kCGWindowOwnerName as String] as? String,
    let layer = w[kCGWindowLayer as String] as? Int,
    let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
    let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
    let bounds = w[kCGWindowBounds as String] as? [String: Any],
    let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
  else { throw SafetyFailure.unavailable("malformed window record") }
  let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
  let onscreen = (w[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true
  // Unknown alpha is treated as opaque, never silently exempted.
  let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
  windows.append(.init(id: id, owner: owner, bundle: bundle, layer: layer, frame: frame,
                       onscreen: onscreen, alpha: alpha))
 }
 let snapshot = InputSafetySnapshot(screen: screenCG, visible: visibleCG, icons: icons, windows: windows, iconMargin: 189)
 for w in windows {
  if let reason = snapshot.exempt(w), reason != "project_app", safetyExceptionsLogged.insert(w.id).inserted {
   print("SAFETY exception=\(reason) owner=\(w.owner) layer=\(w.layer) window=\(w.id) bounds=\(w.frame) onscreen=\(w.onscreen) alpha=\(w.alpha)"); fflush(stdout)
  }
 }
 return snapshot
}
enum SafetyFailure: Error { case unavailable(String) }
func safetyPoint(_ p: CGPoint, label: String, emergencyRelease: Bool = false) -> Bool {
 do {
  let s = try safetySnapshot()
  guard let raw = ProcessInfo.processInfo.environment["MYCATS_SAFE_AREA"],
    let data = raw.data(using: .utf8), let a = try? JSONDecoder().decode([Double].self, from: data),
    a.count == 4, a[2] >= 8 * Double(s.iconMargin), a[3] >= 280 else {
   throw SafetyFailure.unavailable("safe area unavailable or too small")
  }
  let allowed = CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
  guard allowed.contains(p) else { throw SafetyFailure.unavailable("point outside planned safe area") }
  if !emergencyRelease, let reason = s.reason(rect: allowed) { throw SafetyFailure.unavailable("safe area changed: " + reason) }
  if let reason = s.reason(point: p) { print("SAFETY CASE_INVALID event=\(label) point=\(p) reason=\(reason)"); fflush(stdout); return false }
  return true
 } catch { print("SAFETY CASE_INVALID event=\(label) point=\(p) reason=\(error)"); fflush(stdout); return false }
}
func safetyRect(_ rect: CGRect) -> Bool {
 do { let s = try safetySnapshot(); if let reason = s.reason(rect: rect) { print("SAFETY capture_rejected reason=\(reason)"); fflush(stdout); return false }; return true }
 catch { print("SAFETY capture_rejected reason=\(error)"); fflush(stdout); return false }
}

if CommandLine.arguments.contains("--selftest") {
 func w(_ id: UInt32, _ owner: String, _ bundle: String?, _ layer: Int, _ rect: CGRect) -> InputSafetySnapshot.Window {
  .init(id: id, owner: owner, bundle: bundle, layer: layer, frame: rect)
 }
 let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
 let visible = CGRect(x: 0, y: 30, width: 1920, height: 975)
 let dock = w(1, "程序坞", "com.apple.dock", 20, screen)
 let smallDock = w(2, "程序坞", "com.apple.dock", 20, .init(x: 100, y: 100, width: 20, height: 20))
 let widget = w(3, "通知中心", "com.apple.notificationcenterui", -100, .init(x: 200, y: 200, width: 40, height: 40))
 let other = w(4, "ChatGPT", "example.other", 3, .init(x: 500, y: 100, width: 100, height: 100))
 let wall = w(5, "Finder", "com.apple.finder", -1, screen)
 let otherNegative = w(6, "Other", "example.other", -1, .init(x: 1250, y: 600, width: 20, height: 20))
 let ownOverlay = w(7, "我家的猫", "local.mycats", 25, screen)
 let ownSettings = w(8, "我家的猫", "local.mycats", 0, .init(x: 1500, y: 100, width: 50, height: 50))
 let gate = InputSafetySnapshot(screen: screen, visible: visible,
  icons: [.init(x: 900, y: 200, width: 40, height: 40)], windows: [dock, smallDock, widget, other, wall, otherNegative, ownOverlay, ownSettings], iconMargin: 189)
 precondition(gate.exempt(dock) == "dock_fullscreen")
 precondition(gate.exempt(smallDock) == nil && gate.exempt(widget) == nil)
 precondition(gate.exempt(wall) == "desktop_layer" && gate.exempt(otherNegative) == nil)
 precondition(gate.exempt(ownOverlay) == "project_app" && gate.exempt(ownSettings) == nil)
 let hidden = InputSafetySnapshot.Window(id: 9, owner: "Other", bundle: "example.other", layer: 3, frame: screen, onscreen: false)
 let transparent = InputSafetySnapshot.Window(id: 10, owner: "Other", bundle: "example.other", layer: 3, frame: screen, alpha: 0)
 let visibleWindow = InputSafetySnapshot.Window(id: 11, owner: "Other", bundle: "example.other", layer: 3, frame: screen, alpha: 0.01)
 precondition(gate.exempt(hidden) == "not_onscreen" && gate.exempt(transparent) == "alpha_zero" && gate.exempt(visibleWindow) == nil)
 precondition(gate.reason(point: .init(x: 110, y: 110))?.contains("window_owner") == true)
 precondition(gate.reason(point: .init(x: 220, y: 220))?.contains("window_owner") == true)
 precondition(gate.reason(point: .init(x: 550, y: 150))?.contains("window_owner") == true)
 precondition(gate.reason(point: .init(x: 1000, y: 220)) == "desktop_icon_margin")
 precondition(gate.reason(point: .init(x: 1000, y: 5)) == "outside_visible_frame")
 precondition(gate.reason(point: .init(x: 1900, y: 600)) == nil)
 precondition(gate.reason(point: .init(x: 1800, y: 100)) == "notification_zone")
 precondition(gate.reason(rect: .init(x: 480, y: 50, width: 480, height: 280)) != nil)
 print("SAFETY SELFTEST PASS: Dock, desktop, widget, layer 3, visibleFrame, icon margin, capture")
 exit(0)
}
if let index = CommandLine.arguments.firstIndex(of: "--check-point"), index + 2 < CommandLine.arguments.count {
 guard let x = Double(CommandLine.arguments[index + 1]), let y = Double(CommandLine.arguments[index + 2]) else { exit(2) }
 let allowed = safetyPoint(CGPoint(x: x, y: y), label: "read_only_check")
 print(allowed ? "SAFE" : "BLOCKED")
 exit(allowed ? 0 : 1)
}
let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
guard service != 0 else { fatalError("IOHIDSystem unavailable") }
defer { IOObjectRelease(service) }
func idle() -> Double {
 guard let v = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber else { fatalError("HIDIdleTime unavailable") }
 return v.doubleValue / 1e9
}
let clock = ProcessInfo.processInfo
var lastOwn: Double? = nil
var lastPosition: CGPoint? = nil
var down = false
var aborted = false
var userReturned = false
var recorder: Process? = nil
var recorderPath: URL? = nil
var captureRect: CGRect? = nil
var lastCaptureCheck = -Double.infinity
var safePoints: [CGPoint] = []
func rememberSafe(_ point: CGPoint) {
 if safePoints.last != point { safePoints.append(point) }
 if safePoints.count > 500 { safePoints.removeFirst(safePoints.count - 500) }
}
func check() {
 if let rect = captureRect, recorder?.isRunning == true,
    clock.systemUptime - lastCaptureCheck >= 0.25 {
   lastCaptureCheck = clock.systemUptime
   if !safetyRect(rect) {
     recorder?.terminate(); recorder?.waitUntilExit()
     if let url = recorderPath { try? FileManager.default.removeItem(at: url) }
     print("STOP recording region obstructed; recording deleted"); fflush(stdout); aborted = true
   }
 }
 if let p = lastPosition, let t = lastOwn, clock.systemUptime - t > 0.3, let actual = CGEvent(source: nil)?.location, hypot(actual.x-p.x, actual.y-p.y) > 2 {
   print("STOP cursor moved without synthetic input"); fflush(stdout); userReturned = true; aborted = true
 }
 if let t = lastOwn, clock.systemUptime - t - idle() > 1.0 {
   print("STOP external input detected uptime=\(clock.systemUptime) idle=\(idle())"); fflush(stdout); userReturned = true; aborted = true
 }
}
func releaseAtLastSafePoint() {
 guard down, !userReturned else { return }
 for point in safePoints.reversed() {
  check(); if userReturned { return }
  guard safetyPoint(point, label: "blocked_drag_recovery", emergencyRelease: true) else { continue }
  check(); if userReturned { return }
  lastOwn = clock.systemUptime
  CGWarpMouseCursorPosition(point)
  lastPosition = point
  guard safetyPoint(point, label: "blocked_drag_mouse_up", emergencyRelease: true) else { continue }
  let e = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .leftMouseUp,
    mouseCursorPosition: point, mouseButton: .left)!
  e.setIntegerValueField(.eventSourceUserData, value: 0x4d5943415453)
  lastOwn = clock.systemUptime; e.post(tap: .cghidEventTap); down = false
  print("SAFETY blocked drag released at last safe point \(point)"); fflush(stdout)
  return
 }
 print("SAFETY no safe point for blocked-drag mouse-up"); fflush(stdout)
}
func event(_ type: CGEventType, _ p: CGPoint) {
 if aborted { return }
 check(); if aborted { return }
 guard safetyPoint(p, label: String(describing: type)) else {
  if down { releaseAtLastSafePoint() }
  aborted = true; return
 }
 rememberSafe(p)
 let src = CGEventSource(stateID: .hidSystemState)
 let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!
 e.setIntegerValueField(.eventSourceUserData, value: 0x4d5943415453)
 lastOwn = clock.systemUptime; e.post(tap: .cghidEventTap); lastPosition = p
 if type == .leftMouseDown { down = true }; if type == .leftMouseUp { down = false }
}
func pause(_ seconds: Double) {
 let until = clock.systemUptime + seconds
 while !aborted && clock.systemUptime < until { check(); usleep(50000) }
}
func move(_ p: CGPoint) { if aborted{return}; check(); if aborted{return}; guard safetyPoint(p, label: "hover_warp") else { if down { releaseAtLastSafePoint() }; aborted = true; return }; rememberSafe(p); lastOwn = clock.systemUptime; CGWarpMouseCursorPosition(p); event(.mouseMoved,p) }
func drag(_ a: CGPoint,_ b: CGPoint) {
 move(a); pause(0.25); event(.leftMouseDown,a); pause(0.12)
 for i in 1...60 { let t=Double(i)/60; event(.leftMouseDragged,CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)); pause(0.025) }
 event(.leftMouseDragged,b); pause(0.15); event(.leftMouseDragged,b); pause(0.15); event(.leftMouseUp,b); pause(0.4)
}

guard let dirPath = ProcessInfo.processInfo.environment["MYCATS_INPUT_DIR"], !dirPath.isEmpty else {
 fatalError("MYCATS_INPUT_DIR is required")
}
let dir = URL(fileURLWithPath: dirPath)
let command = dir.appendingPathComponent("driver.command")
let status = dir.appendingPathComponent("driver.status")
let initial = idle()
print("START idle=\(initial) uptime=\(clock.systemUptime)"); fflush(stdout)
if let i = CommandLine.arguments.firstIndex(of: "--emergency-warp-release"),
  CommandLine.arguments.count == i + 3,
  let x = Double(CommandLine.arguments[i + 1]), let y = Double(CommandLine.arguments[i + 2]) {
  guard initial >= 2, CGEventSource.buttonState(.hidSystemState, button: .left),
    let before = CGEvent(source: nil)?.location else {
    print("STOP emergency release: input not idle or button is up"); exit(2)
  }
  let firstLastInput = clock.systemUptime - initial
  let deadline = clock.systemUptime + 2.1
  while clock.systemUptime < deadline {
    guard clock.systemUptime - idle() <= firstLastInput + 0.2,
      let current = CGEvent(source: nil)?.location,
      hypot(current.x - before.x, current.y - before.y) < 2,
      CGEventSource.buttonState(.hidSystemState, button: .left) else {
      print("STOP emergency release: real input or button state changed"); exit(2)
    }
    usleep(50000)
  }
  let point = CGPoint(x: x, y: y)
  guard safetyPoint(point, label: "emergency_warp_release"),
    clock.systemUptime - idle() <= firstLastInput + 0.2 else {
    print("STOP emergency release: unsafe point or input"); exit(2)
  }
  lastOwn = clock.systemUptime
  CGWarpMouseCursorPosition(point)
  lastPosition = point
  event(.leftMouseUp, point)
  guard !aborted else { exit(2) }
  usleep(100000)
  let pressed = CGEventSource.buttonState(.hidSystemState, button: .left)
  print("EMERGENCY_RELEASE point=\(point) leftPressed=\(pressed)")
  exit(pressed ? 3 : 0)
}
if initial < 120 { print("STOP initial HID idle less than 120s"); exit(2) }
lastOwn = clock.systemUptime - initial
func report(_ text:String) { let line = "\(text) mono=\(clock.systemUptime)"; print(line); fflush(stdout); try? line.write(to:status,atomically:true,encoding:.utf8) }
// Recovery is allowed only for the same held synthetic drag, after two minutes
// of idleness and a fresh per-point safety check. Never move the pointer.
if let i = CommandLine.arguments.firstIndex(of: "--release-stuck"),
  CommandLine.arguments.count == i + 4,
  let lastSyntheticHID = Double(CommandLine.arguments[i + 1]),
  let x = Double(CommandLine.arguments[i + 2]), let y = Double(CommandLine.arguments[i + 3]) {
  guard clock.systemUptime - initial <= lastSyntheticHID + 1,
    CGEventSource.buttonState(.hidSystemState, button: .left),
    let p = CGEvent(source: nil)?.location, hypot(p.x - x, p.y - y) < 2 else {
    print("STOP release-stuck: intervening input, changed cursor, or button already up"); exit(2)
  }
  check()
  guard !aborted, safetyPoint(p, label: "release_stuck"),
    let current = CGEvent(source: nil)?.location, hypot(current.x - p.x, current.y - p.y) < 2,
    clock.systemUptime - idle() <= lastSyntheticHID + 1 else {
    print("STOP release-stuck: point unsafe or state changed"); exit(2)
  }
  event(.leftMouseUp, p)
  guard !aborted else { exit(2) }
  print("RELEASE_STUCK_SENT at=\(p) uptime=\(clock.systemUptime)")
  exit(0)
}
report("READY uptime=\(clock.systemUptime)")
while !aborted {
 check(); if aborted { break }
 if FileManager.default.fileExists(atPath:command.path), let text = try? String(contentsOf:command,encoding:.utf8) {
  try? FileManager.default.removeItem(at:command)
  let parts=text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
  if parts.isEmpty { continue }
  report("BEGIN \(text)")
  switch parts[0] {
  case "recordframes":
   guard CGPreflightScreenCaptureAccess() else {
    report("CASE_INVALID screen recording permission not granted; no prompt requested")
    aborted = true
    break
   }
   guard recorder?.isRunning != true, parts.count == 7,
     let x = Double(parts[3]), let y = Double(parts[4]),
     let w = Double(parts[5]), let h = Double(parts[6]), w >= 480, h >= 280 else {
    report("ERROR recordframes requires name seconds x y width height"); break
   }
   let rect = CGRect(x: x, y: y, width: w, height: h)
   guard safetyRect(rect) else { report("CASE_INVALID unsafe capture rectangle"); aborted = true; break }
   let output = dir.appendingPathComponent(parts[1])
   guard !FileManager.default.fileExists(atPath: output.path) else {
    report("ERROR output already exists"); break
   }
   guard let helper = ProcessInfo.processInfo.environment["MYCATS_FRAME_RECORDER"],
     helper.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: helper) else {
    report("ERROR MYCATS_FRAME_RECORDER is not an executable"); break
   }
   let process = Process()
   process.executableURL = URL(fileURLWithPath: helper)
   process.arguments = [parts[3], parts[4], parts[5], parts[6], parts[2], output.path]
   do { try process.run(); recorder = process; recorderPath = output; captureRect = rect
    report("RECORDING_FRAMES \(parts[1]) pid=\(process.processIdentifier)")
   } catch { report("ERROR recorder \(error)"); aborted = true }
  case "record":
   guard CGPreflightScreenCaptureAccess() else {
    report("CASE_INVALID screen recording permission not granted; no prompt requested")
    aborted = true
    break
   }
   if recorder?.isRunning == true { report("ERROR recording already in progress"); break }
   guard parts.count == 7, let x = Double(parts[3]), let y = Double(parts[4]),
     let w = Double(parts[5]), let h = Double(parts[6]), w >= 480, h >= 280 else {
     report("ERROR record requires name seconds x y width height (minimum 480x280)"); break
   }
   let rect = CGRect(x: x, y: y, width: w, height: h)
   guard safetyRect(rect) else { report("CASE_INVALID unsafe capture rectangle"); aborted = true; break }
   let output = dir.appendingPathComponent(parts[1])
   let process=Process(); process.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
   process.arguments=["-x","-C","-v","-V",parts[2],"-R\(Int(x)),\(Int(y)),\(Int(w)),\(Int(h))",output.path]
   do { try process.run(); recorder=process; recorderPath=output; captureRect=rect; report("RECORDING \(parts[1]) pid=\(process.processIdentifier)") } catch { report("ERROR recorder \(error)"); aborted = true }
  case "move":
   let p = CGPoint(x: Double(parts[1])!, y: Double(parts[2])!); move(p); pause(0.2); report("DONE move")
  case "drag":
   let v=parts[1...4].map { Double($0)! }; drag(CGPoint(x:v[0],y:v[1]),CGPoint(x:v[2],y:v[3])); report("DONE drag")
  case "wiggle":
   let x=Double(parts[1])!, y=Double(parts[2])!
   let a=CGPoint(x:x,y:y); move(a); pause(0.25); event(.leftMouseDown,a); pause(0.12)
   var p=a
   for i in 1...110 { let t=Double(i)/110.0; p=CGPoint(x:x+120*t,y:y-40+40*cos(t*Double.pi*4)); event(.leftMouseDragged,p); pause(0.025) }
   event(.leftMouseUp,p); report("DONE wiggle")
  case "hover":
   let p=CGPoint(x:Double(parts[1])!,y:Double(parts[2])!); move(p); pause(Double(parts[3]) ?? 1); report("DONE hover")
  case "click":
   let p=CGPoint(x:Double(parts[1])!,y:Double(parts[2])!); move(p); pause(0.15); event(.leftMouseDown,p); pause(0.08); event(.leftMouseUp,p); report("DONE click")
  case "quit":
   if recorder?.isRunning == true { recorder?.terminate(); recorder?.waitUntilExit() }; report("DONE quit"); exit(0)
  default: report("ERROR invalid command")
  }
 }
 usleep(50000)
}
if down, let p=lastPosition, !userReturned {
 if safetyPoint(p, label: "emergency_mouse_up", emergencyRelease: true) {
  let e=CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:p,mouseButton:.left)!
  e.post(tap:.cghidEventTap)
 } else { print("SAFETY mouse-up blocked at last position; no event was sent") }
}
if down && userReturned { print("SAFETY external input while button down; no further mouse event sent") }
if recorder?.isRunning == true { recorder?.terminate(); recorder?.waitUntilExit() }
if let path = recorderPath { try? FileManager.default.removeItem(at: path) }
report("STOP safety guard or external input, recording stopped and deleted")
exit(3)
