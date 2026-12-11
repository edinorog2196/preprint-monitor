// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ArxivMonitor",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ArxivMonitor", targets: ["ArxivMonitor"])],
    targets: [
        .target(name: "MonitorCore"),
        .executableTarget(name: "ArxivMonitor", dependencies: ["MonitorCore"]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"])
    ],
    swiftLanguageModes: [.v5]
)
