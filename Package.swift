// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Vekori",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Vekori", targets: ["OrbitRing"])],
    targets: [
        .executableTarget(name: "OrbitRing"),
        .testTarget(name: "OrbitRingTests", dependencies: ["OrbitRing"])
    ]
)
