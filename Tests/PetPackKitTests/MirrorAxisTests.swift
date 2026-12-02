import Foundation
import Testing

@testable import PetPackKit

@Test func symmetryAxisFindsBodyDespiteOneSidedTail() throws {
  var mask = AlphaMask(width: 20, height: 10, alpha: [UInt8](repeating: 0, count: 200))
  for y in 1..<9 { for x in 6..<14 { mask.alpha[y * 20 + x] = 255 } }
  for x in 14..<19 { mask.alpha[8 * 20 + x] = 255 }
  let result = try #require(MirrorAxis.find(mask: mask, footX: 11))
  #expect(result.x == 10)
  #expect(result.iou > result.footAxisIoU)
}
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
func inspectRealFrontMirrorAxis() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let package = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let pose = try #require(package.poses.first { $0.name == "front" })
  let image = try RasterImage.readPNG(root.appendingPathComponent(pose.image))
  let mask = MaskGeometry.mask(of: image)
  let axis = try #require(MirrorAxis.find(mask: mask, footX: pose.foot.x))
  print(
    "MIRROR-PROBE role=\(package.id) footX=\(pose.foot.x) bestAxisX=\(axis.x) footIoU=\(axis.footAxisIoU) bestIoU=\(axis.iou) displayedShiftPoints=\(2*(axis.x-pose.foot.x)*160/package.body.sittingHeight)"
  )
}
