import Core
import Sense
import Testing

@Test func occlusionUsesUnionAndThirtyPercentThreshold() {
  let icon = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let a = WorldRect(minX: 0, minY: 0, maxX: 20, maxY: 100)
  let b = WorldRect(minX: 10, minY: 0, maxX: 30, maxY: 100)
  #expect(abs(WorldGeometry.coveredFraction(of: icon, by: [a, b]) - 0.3) < 1e-9)
  var s = SnapshotAccumulator(available: icon)
  s.updateFolders(.success([WorldFolder(id: "x", bounds: icon)]), now: 0)
  s.updateWindows(front: nil, occluders: [a, b])
  #expect(s.snapshot.folders.count == 1)
  s.updateWindows(front: nil, occluders: [WorldRect(minX: 0, minY: 0, maxX: 31, maxY: 100)])
  #expect(s.snapshot.folders.isEmpty)
}
@Test func finderFailureRetainsThenExpiresAndDenialDisables() {
  let screen = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let folder = WorldFolder(id: "x", bounds: screen)
  var s = SnapshotAccumulator(available: screen)
  s.updateFolders(.success([folder]), now: 0)
  s.updateFolders(.failure, now: 1)
  s.updateFolders(.failure, now: 10.99)
  #expect(s.snapshot.folders == [folder])
  s.updateFolders(.failure, now: 11)
  #expect(s.snapshot.folders.isEmpty)
  s.updateFolders(.success([folder]), now: 12)
  s.updateFolders(.denied, now: 13)
  #expect(!s.snapshot.foldersAuthorized)
  #expect(s.snapshot.folders.isEmpty)
}
@Test func snapshotIsValueCopyAndScreenUpdates() {
  let a = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let b = WorldRect(minX: 0, minY: 0, maxX: 200, maxY: 200)
  var s = SnapshotAccumulator(available: a)
  let old = s.snapshot
  s.updateScreen(b)
  #expect(old.available == a)
  #expect(s.snapshot.available == b)
}

@Test func finderParserFiltersFoldersAndConvertsIconCenters() throws {
  let screen = WorldRect(minX: 0, minY: 0, maxX: 1920, maxY: 1080)
  let values = try FinderFolderParser.parse(
    classes: [FinderFolderParser.folderClass, 0x6364_6973, 0x6669_6c65],
    positions: [
      WorldPoint(x: 100, y: 200), WorldPoint(x: 300, y: 400), WorldPoint(x: 500, y: 600),
    ], iconSize: 64, screen: screen)
  #expect(values.count == 1)
  #expect(values[0].bounds == WorldRect(minX: 68, minY: 848, maxX: 132, maxY: 912))
  #expect(throws: FinderQueryFailure.self) {
    try FinderFolderParser.parse(
      classes: [FinderFolderParser.folderClass], positions: [], iconSize: 64, screen: screen)
  }
}

@Test func offscreenAreaAndWindowsAreCombinedWithoutDoubleCounting() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let icon = WorldFolder(id: "x", bounds: WorldRect(minX: -20, minY: 0, maxX: 80, maxY: 100))
  var a = SnapshotAccumulator(available: bounds)
  a.updateFolders(.success([icon]), now: 0)
  #expect(a.snapshot.folders.count == 1)
  a.updateWindows(front: nil, occluders: [WorldRect(minX: 0, minY: 0, maxX: 15, maxY: 100)])
  #expect(a.snapshot.folders.isEmpty)
}

@Test func folderDiagnosticsMatchesVisibilityAndReportsWindowAndOutside() throws {
  let screen = WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 200)
  let visible = WorldFolder(id: "a", bounds: .init(minX: 10, minY: 0, maxX: 110, maxY: 100))
  let blocked = WorldFolder(id: "b", bounds: .init(minX: 130, minY: 0, maxX: 230, maxY: 100))
  let outside = WorldFolder(id: "c", bounds: .init(minX: 460, minY: 0, maxX: 560, maxY: 100))
  let w = WorldWindow(
    ownerPID: 42, number: 77, bounds: .init(minX: 130, minY: 0, maxX: 170, maxY: 100))
  var s = SnapshotAccumulator(available: screen)
  #expect(s.folderDiagnostics.status == "not_yet_queried")
  s.updateFolders(.success([visible, blocked, outside]), now: 0)
  s.updateWindows(front: w, occluderWindows: [w])
  let d = s.folderDiagnostics
  #expect(d.finderCount == 3 && d.usableCount == 1 && d.status == "ok")
  #expect(s.snapshot.folders == [visible])
  let blockedDiagnostic = try #require(d.candidates.first { $0.id == "b" })
  #expect(!blockedDiagnostic.usable && blockedDiagnostic.blockers == [w])
  #expect(abs(blockedDiagnostic.coveredFraction - 0.4) < 1e-9)
  let outsideDiagnostic = try #require(d.candidates.first { $0.id == "c" })
  #expect(!outsideDiagnostic.usable && outsideDiagnostic.blockers.isEmpty)
  #expect(abs(outsideDiagnostic.outsideFraction - 0.6) < 1e-9)
  s.updateFolders(.failure, now: 1)
  #expect(
    s.folderDiagnostics.status == "failure_using_previous" && s.folderDiagnostics.finderCount == 3)
  s.updateFolders(.failure, now: 11)
  #expect(
    s.folderDiagnostics.status == "failure_expired" && s.folderDiagnostics.finderCount == 3
      && s.folderDiagnostics.retainedCount == 0)
  s.updateFolders(.denied, now: 12)
  #expect(!s.folderDiagnostics.authorized && s.folderDiagnostics.status == "denied")
}

@Test func objectDiagnosticsLogAtMostOncePerMinute() {
  var throttle = ObjectsLogThrottle()
  let results = [0.0, 59.99, 60, 60, 59, 120].map { throttle.due(at: $0) }
  #expect(results == [true, false, true, false, false, true])
}

@Test func snapshotPreservesOrdinaryWindowsInFrontToBackOrder() {
  var accumulator = SnapshotAccumulator(available: .init(minX: 0, minY: 0, maxX: 800, maxY: 600))
  let front = WorldWindow(
    ownerPID: 1, number: 11, bounds: .init(minX: 0, minY: 0, maxX: 400, maxY: 300))
  let rear = WorldWindow(
    ownerPID: 2, number: 22, bounds: .init(minX: 100, minY: 0, maxX: 600, maxY: 400))
  accumulator.updateWindows(front: front, occluderWindows: [front, rear])
  #expect(accumulator.snapshot.windows == [front, rear])
}

@Test func perDisplaySnapshotsReuseFinderResultsAndFilterIndependently() {
  let left = WorldRect(minX: -1000, minY: 0, maxX: 0, maxY: 800)
  let right = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let leftFolder = WorldFolder(
    id: "left", bounds: .init(minX: -900, minY: 100, maxX: -800, maxY: 200))
  let rightFolder = WorldFolder(
    id: "right", bounds: .init(minX: 100, minY: 100, maxX: 200, maxY: 200))
  var accumulator = SnapshotAccumulator(available: right)
  accumulator.updateFolders(.success([leftFolder, rightFolder]), now: 0)
  #expect(accumulator.snapshot.folders.map(\.id) == ["right"])
  #expect(accumulator.snapshot(available: left).folders.map(\.id) == ["left"])
  #expect(accumulator.snapshot.available == right)  // Derivation does not mutate the source.
  accumulator.updateWindows(front: nil, occluders: [leftFolder.bounds])
  #expect(accumulator.snapshot(available: left).folders.isEmpty)
  #expect(accumulator.snapshot(available: right).folders.map(\.id) == ["right"])
  accumulator.updateFolders(.failure, now: 3)
  #expect(accumulator.snapshot(available: right).folders.map(\.id) == ["right"])
  accumulator.updateFolders(.failure, now: 13)
  #expect(accumulator.snapshot(available: left).folders.isEmpty)
  #expect(accumulator.snapshot(available: right).folders.isEmpty)
}
