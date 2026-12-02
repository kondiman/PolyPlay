// swift-tools-version:5.9
import PackageDescription
import Foundation

// FFmpeg-udsnittet bygges af scripts/build-ffmpeg.sh til vendor/ffmpeg
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let ffmpeg = root + "/vendor/ffmpeg"

let package = Package(
    name: "PolyPlay",
    platforms: [.macOS(.v12)],
    targets: [
        .target(
            name: "CPolyDemux",
            path: "Sources/CPolyDemux",
            cSettings: [
                .unsafeFlags(["-I", ffmpeg + "/include", "-O3"])
            ],
            linkerSettings: [
                .unsafeFlags(["-L", ffmpeg + "/lib"]),
                .linkedLibrary("avformat"),
                .linkedLibrary("avcodec"),
                .linkedLibrary("swresample"),
                .linkedLibrary("avutil")
            ]
        ),
        .executableTarget(
            name: "PolyPlay",
            dependencies: ["CPolyDemux"],
            path: "Sources/PolyPlay",
            linkerSettings: [
                // dylibs ligger i Poly Play.app/Contents/Frameworks
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        )
    ]
)
