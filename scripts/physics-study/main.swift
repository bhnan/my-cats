import Core
import Foundation
import Physics

struct P: Decodable {
  var x: Double
  var y: Double
}
struct C: Decodable { var points: [P] }
struct Canvas: Decodable { var height: Double }
struct Mat: Decodable {
  var density: Double
  var restitution: Double
  var friction: Double
  var linearDamping: Double
  var angularDamping: Double
}
struct Pack: Decodable {
  var anchors: [String: P]
  var collision: C
  var canvas: Canvas
  var physics: Mat
}
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let pack = try JSONDecoder().decode(Pack.self, from: Data(contentsOf: input))
let attach = pack.anchors["attachment"]!
let scale = 100.0 / pack.canvas.height
let polygon = pack.collision.points.map {
  WorldPoint(x: ($0.x - attach.x) * scale, y: (attach.y - $0.y) * scale)
}
let material = PhysicsMaterial(
  density: pack.physics.density, restitution: pack.physics.restitution,
  friction: pack.physics.friction, linearDamping: pack.physics.linearDamping,
  angularDamping: pack.physics.angularDamping)
let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let duration = 20.0
let anchorX = 800.0
let anchorY = 700.0
for profile in [
  "still", "slow", "medium", "fast", "fast_stop", "slow_stop", "still_after_impulse",
  "still_paw_repeated", "paw_contact",
  "jitter", "small_1hz", "small_15hz", "small_2hz", "moderate_1hz", "still_with_cat", "slow_30hz",
  "fast_30hz",
] {
  let fps = profile.hasSuffix("_30hz") ? 30.0 : 60.0
  let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1600, maxY: 1000))
  let a = WorldPoint(x: anchorX, y: anchorY)
  try world.addRope(
    id: "rope", anchor: a, segmentLength: 12, lureID: "lure", lurePolygon: polygon,
    lureMaterial: material)
  if profile == "still_with_cat" {
    try world.addCat(
      id: "cat", foot: WorldPoint(x: 800, y: 511),
      polygon: [
        WorldPoint(x: -80, y: -60), WorldPoint(x: 80, y: -60), WorldPoint(x: 80, y: 100),
        WorldPoint(x: -80, y: 100),
      ])
  }
  var contactCount = 0
  var pawOrigin: WorldPoint?
  var pawHit = false
  var pawEvents: [String] = []
  var rows = [
    "t,anchor_x,anchor_y,lure_origin_x,lure_origin_y,rendered_center_x,rendered_center_y,velocity_x,velocity_y,speed,angle,rope_span,center_speed,actual_anchor_x,actual_anchor_y"
  ]
  var first: WorldPoint?
  var last: WorldPoint?
  var maxSpeed = 0.0
  var maxStep = 0.0
  var lastAnchorX = anchorX
  for i in 0..<Int(duration * fps) {
    let t = Double(i) / fps
    let dx: Double
    switch profile {
    case "slow", "slow_30hz": dx = 50 * sin(2 * .pi * 0.2 * t)
    case "medium": dx = 300 * sin(2 * .pi * 0.5 * t)
    case "fast", "fast_30hz": dx = 120 * sin(2 * .pi * 2 * t)
    case "fast_stop": dx = t < 2 ? 120 * sin(2 * .pi * 2 * t) : 0
    case "slow_stop": dx = t < 2.5 ? 50 * sin(2 * .pi * 0.2 * t) : 0
    case "jitter": dx = 0.25 * sin(2 * .pi * 8 * t)
    case "small_1hz": dx = 10 * sin(2 * .pi * 1 * t)
    case "small_15hz": dx = 10 * sin(2 * .pi * 1.5 * t)
    case "small_2hz": dx = 10 * sin(2 * .pi * 2 * t)
    case "moderate_1hz": dx = 30 * sin(2 * .pi * 1 * t)
    default: dx = 0
    }
    if profile == "paw_contact" && i == 299 {
      let point = try world.snapshot("lure").position
      pawOrigin = WorldPoint(x: point.x, y: point.y - 30)
      try world.addPaw(
        id: "paw.test", position: WorldPoint(x: point.x - 90, y: point.y - 30), radius: 15)
    }
    if profile == "paw_contact" && i == 300, let origin = pawOrigin {
      try world.moveCat("paw.test", to: WorldPoint(x: origin.x + 90, y: origin.y))
    }
    if profile == "still_after_impulse" && i == 300 {
      try world.applyVelocityChange("lure", metresPerSecond: WorldPoint(x: 1.5, y: 0))
    }
    if profile == "still_paw_repeated" && i >= 300 && (i - 300) % 120 == 0 {
      try world.applyVelocityChange("lure", metresPerSecond: WorldPoint(x: 1.5, y: 0))
    }
    if anchorX + dx != lastAnchorX {
      try world.moveRopeAnchor("rope", to: WorldPoint(x: anchorX + dx, y: anchorY))
      lastAnchorX = anchorX + dx
    }
    world.advance(elapsed: 1 / fps) { step, contacts in
      if profile == "paw_contact" && !pawHit
        && contacts.contains(where: { Set([$0.first, $0.second]) == Set(["paw.test", "lure"]) })
      {
        do {
          let before = try world.snapshot("lure").velocity
          try world.applyVelocityChange("lure", metresPerSecond: WorldPoint(x: 1.7, y: 0))
          let after = try world.snapshot("lure").velocity
          pawHit = true
          let message =
            "paw end-to-end contact step=\(step) t=\(t) source=\(contacts) before=\(before) after=\(after)"
          pawEvents.append(message)
          print(message)
        } catch { print("paw impulse error: \(error)") }
      }
    }
    if profile == "paw_contact" && i == 301 { try world.remove("paw.test") }
    contactCount += world.contacts.count
    let s = try world.snapshot("lure")
    let rp = try world.ropePoints("rope")
    let center = WorldPoint(
      x: s.position.x + sin(s.angle) * 45, y: s.position.y - cos(s.angle) * 45)
    if first == nil { first = center }
    let centerSpeed = last.map { hypot(center.x - $0.x, center.y - $0.y) * fps } ?? 0
    if let p = last { maxStep = max(maxStep, hypot(center.x - p.x, center.y - p.y)) }
    last = center
    let speed = hypot(s.velocity.x, s.velocity.y)
    maxSpeed = max(maxSpeed, speed)
    let span = hypot(rp.first!.x - rp.last!.x, rp.first!.y - rp.last!.y)
    rows.append(
      String(
        format: "%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f",
        t + 1 / fps,
        anchorX + dx,
        anchorY, s.position.x, s.position.y, center.x, center.y, s.velocity.x, s.velocity.y, speed,
        s.angle, span, centerSpeed, rp.first!.x, rp.first!.y))
  }
  try (rows.joined(separator: "\n") + "\n").write(
    to: out.appendingPathComponent(profile + ".csv"), atomically: true, encoding: .utf8)
  if profile == "paw_contact" {
    try (pawEvents.joined(separator: "\n") + "\n").write(
      to: out.appendingPathComponent("paw-contact.log"), atomically: true, encoding: .utf8)
  }
  if profile == "paw_contact" && !pawHit {
    print("FAIL: paw did not contact lure")
    exit(1)
  }
  print(
    String(
      format: "%@ maxCOMspeed=%.2f pt/s maxFrameCenterDelta=%.2f pt", profile, maxSpeed, maxStep)
      + " contacts=\(contactCount)")
}
let ballMaterial = PhysicsMaterial(
  density: 1, restitution: 0.45, friction: 0.6,
  linearDamping: 0.1, angularDamping: 0.3)
for i in 0..<8 {
  let ground = try GroundBallWorld(
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1600, maxY: 1000),
    center: WorldPoint(x: 800, y: 500), radius: 20, material: ballMaterial)
  try ground.beginDrag()
  try ground.drag(to: WorldPoint(x: 800, y: 540))
  let theta = Double(i) * .pi / 4
  try ground.endDrag(velocity: WorldPoint(x: 1000 * cos(theta), y: 1000 * sin(theta)))
  var rows = ["t,ground_x,ground_y,height,screen_y,vx,vy,vz"]
  for frame in 0..<1200 {
    try ground.advance(elapsed: 1.0 / 60)
    let s = try ground.snapshot()
    rows.append(
      String(
        format: "%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f",
        Double(frame + 1) / 60, s.ground.x, s.ground.y, s.height, s.screen.y,
        s.velocity.x, s.velocity.y, s.verticalVelocity))
  }
  try (rows.joined(separator: "\n") + "\n").write(
    to: out.appendingPathComponent("ball_\(i * 45).csv"), atomically: true, encoding: .utf8)
  print("ball direction \(i * 45) complete")
}
