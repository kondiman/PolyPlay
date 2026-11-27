// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PolyPlay",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "PolyPlay",
            path: "Sources/PolyPlay"
        )
    ]
)
