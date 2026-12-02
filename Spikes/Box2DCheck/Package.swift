// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "Box2DCheck",
  platforms: [.macOS("27.0")],
  targets: [
    .target(
      name: "box2d",
      path: "Vendor/box2d",
      exclude: ["LICENSE", "src/box2d.natvis", "src/box2d.pc.in", "src/CMakeLists.txt", "src/contact_solver_wide.inl", "src/recording_ops.inl"],
      sources: ["src"],
      publicHeadersPath: "include",
      cSettings: [.headerSearchPath("include"), .headerSearchPath("src")]
    ),
    .executableTarget(name: "Box2DCheck", dependencies: ["box2d"]),
  ],
  cLanguageStandard: .c17
)
