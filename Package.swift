// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetingScribe",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ScribeCore", targets: ["ScribeCore"]),
        .library(name: "ScribeAudio", targets: ["ScribeAudio"]),
    ],
    targets: [
        .target(name: "ScribeCore"),
        .testTarget(name: "ScribeCoreTests", dependencies: ["ScribeCore"]),
        .target(name: "ScribeAudio", dependencies: ["ScribeCore"]),
        .testTarget(name: "ScribeAudioTests", dependencies: ["ScribeAudio"]),
    ]
)
