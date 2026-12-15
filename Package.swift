// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "hum",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "hum", targets: ["hum"]),
    ],
    targets: [
        // Prebuilt transcribe.cpp (ggml + Metal). Fetched by scripts/fetch-deps.sh.
        .binaryTarget(name: "CTranscribe", path: "Vendor/TranscribeCpp.xcframework"),
        // Upstream Swift wrapper, vendored verbatim from transcribe.cpp bindings/swift.
        .target(
            name: "TranscribeCpp",
            dependencies: ["CTranscribe"],
            path: "Vendor/TranscribeCpp",
            exclude: ["LICENSE"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Foundation"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),
        .executableTarget(
            name: "hum",
            dependencies: ["TranscribeCpp"],
            path: "Sources/hum",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(
            name: "humTests",
            dependencies: ["hum"],
            path: "Tests/humTests",
            resources: [.copy("emoticons.json")]
        ),
    ]
)
