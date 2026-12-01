// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = []
var targets: [Target] = [
    .target(name: "DiskStationCore"),
    .testTarget(name: "DiskStationCoreTests", dependencies: ["DiskStationCore"])
]

#if os(macOS)
products.append(.executable(name: "SynologyWake", targets: ["SynologyWake"]))
targets.append(.executableTarget(name: "SynologyWake", dependencies: ["DiskStationCore"]))
#endif

let package = Package(
    name: "SynologyWake",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
