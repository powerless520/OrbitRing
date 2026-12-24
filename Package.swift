// swift-tools-version: 5.9
import PackageDescription
import Foundation

let corePath = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent(".build/orbit-core").path

let package = Package(
    name: "OrbitRing",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "OrbitRing", targets: ["OrbitRing"])],
    targets: [
        .systemLibrary(name: "COrbitCore", path: "Core/include"),
        .executableTarget(name: "OrbitRing", dependencies: ["COrbitCore"],
                          linkerSettings: [.unsafeFlags(["-L", corePath])]),
        .testTarget(name: "OrbitRingTests", dependencies: ["OrbitRing"])
    ]
)
