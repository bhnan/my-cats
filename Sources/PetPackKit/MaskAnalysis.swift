import Foundation

/// A row-major alpha plane in top-left-origin pixel coordinates.
public struct AlphaMask: Equatable, Sendable {
  public let width: Int
  public let height: Int
  public var alpha: [UInt8]

  public init(width: Int, height: Int, alpha: [UInt8]) {
    precondition(width > 0 && height > 0 && alpha.count == width * height)
    self.width = width
    self.height = height
    self.alpha = alpha
  }

  public struct SpeckStats: Equatable, Sendable {
    public var distanceOnly = 0
    public var belowOnly = 0
    public var both = 0
    public var removedPixels = 0
    public var removedComponents: Int { distanceOnly + belowOnly + both }
    public init() {}
    public mutating func add(_ other: SpeckStats) {
      distanceOnly += other.distanceOnly
      belowOnly += other.belowOnly
      both += other.both
      removedPixels += other.removedPixels
    }
  }
  /// Removes small 8-connected components if farther than 3% of frame width
  /// from the subject OR if their centroid lies below the subject's lowest row.
  /// All alpha > 0 counts as foreground (after the 0.05 alpha cutoff).
  @discardableResult public mutating func removeSpecks() -> SpeckStats {
    let count = width * height
    var labels = [Int](repeating: -1, count: count)
    var components: [[Int]] = []
    for index in 0..<count where alpha[index] > 0 && labels[index] == -1 {
      let label = components.count
      var points = [index]
      labels[index] = label
      var cursor = 0
      while cursor < points.count {
        let p = points[cursor]
        cursor += 1
        let x = p % width
        let y = p / width
        for dy in -1...1 {
          for dx in -1...1 where dx != 0 || dy != 0 {
            let nx = x + dx
            let ny = y + dy
            guard nx >= 0 && nx < width && ny >= 0 && ny < height else { continue }
            let next = ny * width + nx
            if alpha[next] > 0 && labels[next] == -1 {
              labels[next] = label
              points.append(next)
            }
          }
        }
      }
      components.append(points)
    }
    guard let main = components.indices.max(by: { components[$0].count < components[$1].count })
    else { return SpeckStats() }
    let minimumArea = Double(components[main].count) * 0.05
    let distance = Double(width) * 0.03
    let radius = Int(ceil(distance))
    let distanceSquared = distance * distance
    let mainBottom = components[main].map { $0 / width }.max()!
    var stats = SpeckStats()
    for component in components.indices
    where component != main && Double(components[component].count) < minimumArea {
      var near = false
      for p in components[component] {
        let x = p % width
        let y = p / width
        for dy in -radius...radius {
          let ny = y + dy
          guard ny >= 0 && ny < height else { continue }
          for dx in -radius...radius where Double(dx * dx + dy * dy) <= distanceSquared {
            let nx = x + dx
            if nx >= 0 && nx < width && labels[ny * width + nx] == main {
              near = true
              break
            }
          }
          if near { break }
        }
        if near { break }
      }
      let centroidY =
        components[component].reduce(0.0) { $0 + Double($1 / width) }
        / Double(components[component].count)
      let below = centroidY > Double(mainBottom)
      let far = !near
      if below || far {
        for p in components[component] { alpha[p] = 0 }
        stats.removedPixels += components[component].count
        if far && below {
          stats.both += 1
        } else if far {
          stats.distanceOnly += 1
        } else {
          stats.belowOnly += 1
        }
      }
    }
    return stats
  }
  /// Compatibility helper; returns the number of removed pixels.
  @discardableResult public mutating func removeDistantSpecks() -> Int {
    removeSpecks().removedPixels
  }

  public struct Edges: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let left = Edges(rawValue: 1 << 0)
    public static let right = Edges(rawValue: 1 << 1)
    public static let top = Edges(rawValue: 1 << 2)
    public static let bottom = Edges(rawValue: 1 << 3)
  }

  /// Reports source edges touched by foreground alpha >= 0.5.
  public func touchedEdges() -> Edges {
    var edges: Edges = []
    for y in 0..<height {
      if alpha[y * width] >= 128 { edges.insert(.left) }
      if alpha[y * width + width - 1] >= 128 { edges.insert(.right) }
    }
    for x in 0..<width {
      if alpha[x] >= 128 { edges.insert(.top) }
      if alpha[(height - 1) * width + x] >= 128 { edges.insert(.bottom) }
    }
    return edges
  }

  /// Applies a 3%-wide linear alpha ramp only at edges touched in this frame.
  @discardableResult public mutating func fadeTouchedEdges() -> Edges {
    let edges = touchedEdges()
    let horizontal = max(1.0, Double(width) * 0.03)
    let vertical = max(1.0, Double(height) * 0.03)
    for y in 0..<height {
      for x in 0..<width {
        var factor = 1.0
        if edges.contains(.left) { factor = min(factor, Double(x) / horizontal) }
        if edges.contains(.right) { factor = min(factor, Double(width - 1 - x) / horizontal) }
        if edges.contains(.top) { factor = min(factor, Double(y) / vertical) }
        if edges.contains(.bottom) { factor = min(factor, Double(height - 1 - y) / vertical) }
        let i = y * width + x
        alpha[i] = UInt8((Double(alpha[i]) * factor).rounded())
      }
    }
    return edges
  }
}
