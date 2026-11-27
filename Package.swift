// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PolyPlay",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "PolyPlay",
            path: "Sources/PolyPlay"
        )
    ]
)
