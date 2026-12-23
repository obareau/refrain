// swift-tools-version:5.10
// Refrain — lecteur M4A avec paroles et renommage, app macOS native (SwiftUI).
import PackageDescription

let package = Package(
    name: "Refrain",
    platforms: [.macOS(.v13)],
    targets: [
        // LAME 3.100, sans modification : macOS ne sait pas écrire le MP3.
        .target(name: "CLame", path: "Sources/CLame", exclude: ["COPYING", "LISEZMOI.md"],
                cSettings: [.define("HAVE_CONFIG_H"), .headerSearchPath("."), .unsafeFlags(["-w"])]),
        .executableTarget(name: "Refrain", dependencies: ["CLame"], path: "Sources/Refrain"),
    ]
)
