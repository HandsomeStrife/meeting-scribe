// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetingScribe",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ScribeCore", targets: ["ScribeCore"]),
        .library(name: "ScribeAudio", targets: ["ScribeAudio"]),
        .library(name: "ScribeTranscribe", targets: ["ScribeTranscribe"]),
    ],
    targets: [
        .target(name: "ScribeCore"),
        .testTarget(name: "ScribeCoreTests", dependencies: ["ScribeCore"]),

        .target(name: "ScribeAudio", dependencies: ["ScribeCore"],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ScribeAudioTests", dependencies: ["ScribeAudio"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),

        .binaryTarget(name: "WhisperFramework", path: "Frameworks/whisper.xcframework"),
        .target(name: "ScribeTranscribe", dependencies: ["ScribeCore", "WhisperFramework"],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "ScribeTranscribeTests",
            dependencies: ["ScribeTranscribe", "ScribeAudio"],
            resources: [.copy("Fixtures/jfk.wav")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .executableTarget(
            name: "scribe-record",
            dependencies: ["ScribeCore", "ScribeAudio", "ScribeTranscribe"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
