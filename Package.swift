// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = []
var dependencies: [Package.Dependency] = []
var targets: [Target] = [
    .target(name: "DiskStationCore"),
    .testTarget(name: "DiskStationCoreTests", dependencies: ["DiskStationCore"])
]

#if os(macOS)
dependencies.append(.package(url: "https://github.com/inket/MBPopup.git", exact: "7.0.0-beta.1"))
products.append(.executable(name: "SynologyWake", targets: ["SynologyWake"]))
targets.append(.executableTarget(name: "SynologyWake", dependencies: [
    "DiskStationCore",
    .product(name: "MBPopup", package: "MBPopup")
]))
#endif

let package = Package(
    name: "SynologyWake",
    platforms: [.macOS(.v14)],
    products: products,
    dependencies: dependencies,
    targets: targets
)
