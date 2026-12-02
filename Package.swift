// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "MyCats",
  platforms: [.macOS("27.0")],
  products: [
    .library(name: "PetPackKit", targets: ["PetPackKit"]),
    .executable(name: "MyCatsApp", targets: ["MyCatsApp"]),
    .executable(name: "petpack", targets: ["petpack"]),
  ],
  targets: [
    .target(name: "Core"),
    .target(name: "PetPackKit", dependencies: ["Core"]),
    .target(name: "Sense", dependencies: ["Core"]),
    .target(name: "Body", dependencies: ["Core", "PetPackKit"]),
    .target(name: "Mind", dependencies: ["Core", "PetPackKit"]),
    .target(name: "NoctaSkyLight", path: "Vendor/NoctaSkyLight", exclude: ["LICENSE", "README.md", "local.patch"]),
    .target(name: "Box2D", path: "Vendor/box2d", exclude: ["LICENSE", "src/box2d.natvis", "src/box2d.pc.in", "src/CMakeLists.txt", "src/contact_solver_wide.inl", "src/recording_ops.inl"], sources: ["src"], publicHeadersPath: "include", cSettings: [.headerSearchPath("include"), .headerSearchPath("src")]),
    .target(name: "Physics", dependencies: ["Core", "Box2D"]),
    .target(name: "Stage", dependencies: ["Core", "PetPackKit", "Physics", "NoctaSkyLight"]),
    .target(name: "RuntimeAdapters", dependencies: ["Core", "Body", "Mind", "PetPackKit", "Physics", "Stage"]),
    .executableTarget(name: "MyCatsApp", dependencies: ["Core", "PetPackKit", "Sense", "Body", "Mind", "Stage", "Physics", "RuntimeAdapters"]),
    .executableTarget(name: "petpack", dependencies: ["PetPackKit"]),
    .testTarget(name: "CoreTests", dependencies: ["Core"]),
    .testTarget(name: "PetPackKitTests", dependencies: ["PetPackKit"]),
    .testTarget(name: "SenseTests", dependencies: ["Sense"]),
    .testTarget(name: "BodyTests", dependencies: ["Body"]),
    .testTarget(name: "StageTests", dependencies: ["Stage", "PetPackKit"]),
    .testTarget(name: "MindTests", dependencies: ["Mind", "Body"]),
    .testTarget(name: "PhysicsTests", dependencies: ["Physics"]),
    .testTarget(name: "RuntimeAdaptersTests", dependencies: ["RuntimeAdapters"]),
  ],
  cLanguageStandard: .c17
)
