import Foundation

// Input: 160x160 gray frames decoded in source order, one byte per pixel.
let path = CommandLine.arguments[1]
let data = try Data(contentsOf: URL(fileURLWithPath: path))
let pixels = 160 * 160
let count = data.count / pixels
precondition(count >= 87 && data.count % pixels == 0)
let bytes = [UInt8](data)
func difference(_ a: Int, _ b: Int) -> Double {
  var sum: Int64 = 0
  let x = a * pixels, y = b * pixels
  for i in 0..<pixels { sum += Int64(abs(Int(bytes[x+i]) - Int(bytes[y+i]))) }
  return Double(sum) / Double(pixels)
}
let motion = (1..<count).map { difference($0-1, $0) }
func mean(_ range: ClosedRange<Int>) -> Double {
  let values = range.map { motion[$0-1] }
  return values.reduce(0,+) / Double(values.count)
}
print("frames=\(count); absolute grayscale difference per pixel, 0–255 scale")
print(String(format: "standing 1...28 mean %.4f; active 29...86 mean %.4f; tail 87...%d mean %.4f", mean(1...28), mean(29...86), count-1, mean(87...(count-1))))
for frame in 1..<count { print(String(format:"motion frame %02d %.4f",frame,motion[frame-1])) }
// The supplied spec's measured gait is ~20 frames. Keep the complete loop within 29...86.
var candidates: [(Int, Double, Double)] = []
for start in 29...67 {
  let end = start + 19
  guard end <= 86 else { continue }
  let seam = difference(start,end)
  let inside = ((start+1)...end).map { motion[$0-1] }.reduce(0,+) / 19.0
  candidates.append((start,seam,inside))
}
candidates.sort { $0.1 < $1.1 }
print("Top 20-frame loops (inclusive start...end), ranked by first/last frame MAD:")
for (start,seam,inside) in candidates.prefix(10) { print(String(format:"%d...%d seam %.4f internal %.4f",start,start+19,seam,inside)) }
