// swift-tools-version: 5.9
import PackageDescription
let package = Package(
  name: "MyCatsSpike",
  platforms: [.macOS("27.0")],
  dependencies: [.package(path: "../..")],
  targets: [.executableTarget(name: "SpikeApp", dependencies: [.product(name: "PetPackKit", package: "my-cats")])]
)
