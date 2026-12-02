import box2d
import Foundation

var worldDef = b2DefaultWorldDef()
worldDef.gravity = b2Vec2(x: 0, y: -9.8)
let world = b2CreateWorld(&worldDef)
defer { b2DestroyWorld(world) }

var groundDef = b2DefaultBodyDef()
groundDef.position = b2Vec2(x: 0, y: -0.5)
let ground = b2CreateBody(world, &groundDef)
var groundBox = b2MakeBox(5, 0.5)
var groundShape = b2DefaultShapeDef()
_ = b2CreatePolygonShape(ground, &groundShape, &groundBox)

var ballDef = b2DefaultBodyDef()
ballDef.type = b2_dynamicBody
ballDef.position = b2Vec2(x: 0, y: 2)
let ball = b2CreateBody(world, &ballDef)
var circle = b2Circle(center: b2Vec2(x: 0, y: 0), radius: 0.2)
var ballShape = b2DefaultShapeDef()
ballShape.density = 1
ballShape.material.restitution = 0.35
_ = b2CreateCircleShape(ball, &ballShape, &circle)

let version = b2GetVersion()
print("Box2D \(version.major).\(version.minor).\(version.revision)")
let dt: Float = 1 / 60
var previousVelocity: Float = 0
var bounced = false
for step in 0...180 {
  if step > 0 { b2World_Step(world, dt, 4) }
  let velocity = b2Body_GetLinearVelocity(ball)
  if !bounced && previousVelocity < 0 && velocity.y > 0.1 {
    bounced = true
    print(String(format: "bounce observed t=%.3f s y=%.4f m vy=%.4f m/s", Double(step) / 60, Double(b2Body_GetPosition(ball).y), Double(velocity.y)))
  }
  previousVelocity = velocity.y
  if step % 30 == 0 {
    let p = b2Body_GetPosition(ball)
    print(String(format: "t=%.1f s x=%.4f m y=%.4f m vy=%.4f m/s", Double(step) / 60, Double(p.x), Double(p.y), Double(velocity.y)))
  }
}

let finalPosition = b2Body_GetPosition(ball)
let finalVelocity = b2Body_GetLinearVelocity(ball)
guard bounced, abs(finalPosition.y - 0.2) < 0.01, abs(finalVelocity.y) < 0.01 else {
  fputs("FAIL: bounce or resting state not observed\n", stderr); exit(1)
}
print("PASS: bounce observed and ball settled")
