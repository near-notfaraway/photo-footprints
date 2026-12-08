// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotoFootprints",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PhotoFootprints", targets: ["PhotoFootprints"])],
    targets: [
        .target(name: "PhotoFootprintsCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "PhotoFootprints", dependencies: ["PhotoFootprintsCore"]),
        .testTarget(name: "PhotoFootprintsCoreTests", dependencies: ["PhotoFootprintsCore"]),
        .testTarget(name: "PhotoFootprintsViewTests", dependencies: ["PhotoFootprints"])
    ]
)
