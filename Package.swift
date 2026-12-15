// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Daymark",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Daymark", targets: ["Daymark"]),
        .executable(name: "daymarkctl", targets: ["DaymarkCLI"]),
        .library(name: "DaymarkCore", targets: ["DaymarkCore"])
    ],
    targets: [
        .target(name: "DaymarkCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "DaymarkSync", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "DaymarkChanges", path: "Companions/Changes/Sources", exclude: ["Application.swift"]),
        .executableTarget(name: "Daymark", dependencies: ["DaymarkCore", "DaymarkChanges", "DaymarkSync"]),
        .executableTarget(name: "DaymarkCLI", dependencies: ["DaymarkCore"]),
        .testTarget(name: "DaymarkSyncTests", dependencies: ["DaymarkSync"]),
        .testTarget(name: "DaymarkCoreTests", dependencies: ["DaymarkCore"])
    ], swiftLanguageModes: [.v5]
)
