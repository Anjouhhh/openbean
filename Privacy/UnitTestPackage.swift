// swift-tools-version:5.10
// Test-only manifest: upstream's Package.swift needs the macOS sherpa-onnx library, which this iPhone build does not fetch.
import PackageDescription

let package = Package(
    name: "openbean-unit-tests",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "OpenBeanKit"),
        .target(name: "OpenBeanLibrary"),
        .testTarget(name: "OpenBeanKitTests", dependencies: ["OpenBeanKit"]),
        .testTarget(name: "OpenBeanLibraryTests", dependencies: ["OpenBeanLibrary"]),
    ]
)
