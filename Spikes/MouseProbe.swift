import AppKit
import CoreGraphics
import Foundation

// User-authorized project test only. Coordinates are main-display points with
// a top-left origin. CGEventPost has no delivery return value; check app logs.
let args=CommandLine.arguments
guard args.count>=4,let x=Double(args[2]),let y=Double(args[3]),["move","click","drag"].contains(args[1]) else {
  fputs("usage: MouseProbe move|click x y | drag x y endX endY milliseconds\n",stderr);exit(2)
}
let start=CGPoint(x:x,y:y)
let status=CGWarpMouseCursorPosition(start);usleep(150_000)
let actual=NSEvent.mouseLocation
print("warp_status=\(status.rawValue) requested_cg=(\(x),\(y)) mouse_appkit=(\(actual.x),\(actual.y))")
guard status == .success else { exit(1) }
func event(_ type:CGEventType,_ p:CGPoint)->CGEvent? {
  CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:p,mouseButton:.left)
}
if args[1] == "click" {
  guard let down=event(.leftMouseDown,start),let up=event(.leftMouseUp,start) else { fputs("CGEvent creation failed\n",stderr);exit(1) }
  down.post(tap:.cghidEventTap);usleep(60_000);up.post(tap:.cghidEventTap)
  print("CGEventPost returned void; verify delivery from application event log")
} else if args[1] == "drag" {
  guard args.count==7,let ex=Double(args[4]),let ey=Double(args[5]),let ms=Int(args[6]),ms>=100,ms<=10000,
        let down=event(.leftMouseDown,start) else { fputs("invalid drag arguments\n",stderr);exit(2) }
  down.post(tap:.cghidEventTap);usleep(100_000)
  let count=max(2,ms/16),end=CGPoint(x:ex,y:ey)
  for i in 1...count {
    let t=Double(i)/Double(count),p=CGPoint(x:x+(ex-x)*t,y:y+(ey-y)*t)
    _ = CGWarpMouseCursorPosition(p)
    event(.leftMouseDragged,p)?.post(tap:.cghidEventTap)
    usleep(useconds_t(ms*1000/count))
  }
  event(.leftMouseUp,end)?.post(tap:.cghidEventTap)
  print("drag posted in \(count) steps; confirm application log")
}
