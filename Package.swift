// swift-tools-version:5.10
// Refrain — lecteur M4A avec paroles et renommage, app macOS native (SwiftUI).
import PackageDescription

let package = Package(
    name: "Refrain",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "Refrain", path: "Sources/Refrain")]
)
