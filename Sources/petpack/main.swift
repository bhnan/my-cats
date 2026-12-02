import Foundation
import PetPackKit

func fail(_ message: String, code: Int32) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(code)
}
let usage = """
  Usage:
    petpack compile <input-directory> --out <output-directory> [--template cat]
    petpack validate <package-directory>
  """
let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage, code: 2) }
do {
  switch command {
  case "validate":
    guard args.count == 2 else { fail(usage, code: 2) }
    let root = URL(fileURLWithPath: args[1], isDirectory: true)
    let warnings = try PackageValidator.validate(at: root)
    for warning in warnings { print("WARNING \(warning)") }
    print("PASS \(root.path)")
  case "compile":
    guard args.count == 4 || args.count == 6, args[2] == "--out" else { fail(usage, code: 2) }
    if args.count == 6 && (args[4] != "--template" || args[5] != "cat") { fail(usage, code: 2) }
    let input = URL(fileURLWithPath: args[1], isDirectory: true)
    let output = URL(fileURLWithPath: args[3], isDirectory: true)
    try ImportCache.compile(input: input, outputRoot: output)
  default: fail(usage, code: 2)
  }
} catch { fail("FAIL \(error)", code: 1) }
