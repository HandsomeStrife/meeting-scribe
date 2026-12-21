// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetingScribe",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ScribeCore", targets: ["ScribeCore"]),
        .library(name: "ScribeAudio", targets: ["ScribeAudio"]),
        .library(name: "ScribeTranscribe", targets: ["ScribeTranscribe"]),
        .library(name: "ScribeDiarize", targets: ["ScribeDiarize"]),
        .library(name: "ScribeCalendar", targets: ["ScribeCalendar"]),
        .library(name: "ScribeDelivery", targets: ["ScribeDelivery"]),
        .library(name: "ScribePipeline", targets: ["ScribePipeline"]),
        .library(name: "MeetingScribeKit", targets: ["MeetingScribeKit"]),
        .executable(name: "MeetingScribe", targets: ["MeetingScribe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/k2-fsa/sherpa-onnx", exact: "2.0.4"),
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

        .target(
            name: "ScribeDiarize",
            dependencies: [
                "ScribeCore",
                .product(name: "sherpa-onnx", package: "sherpa-onnx"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ScribeDiarizeTests",
            dependencies: ["ScribeDiarize", "ScribeCore"],
            resources: [.copy("Fixtures/two-speakers.wav")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .target(
            name: "ScribeCalendar",
            dependencies: ["ScribeCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ScribeCalendarTests",
            dependencies: ["ScribeCalendar", "ScribeCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .target(
            name: "ScribeDelivery",
            dependencies: ["ScribeCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ScribeDeliveryTests",
            dependencies: ["ScribeDelivery", "ScribeCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .target(
            name: "ScribePipeline",
            dependencies: ["ScribeCore", "ScribeTranscribe", "ScribeDiarize", "ScribeCalendar"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ScribePipelineTests",
            dependencies: ["ScribePipeline", "ScribeCore"],
            resources: [.copy("Fixtures/two-speakers.wav")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .executableTarget(
            name: "scribe-record",
            dependencies: ["ScribeCore", "ScribeAudio", "ScribeTranscribe", "ScribePipeline", "ScribeDelivery"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .executableTarget(
            name: "scribe-retx",
            dependencies: ["ScribeCore", "ScribeTranscribe", "ScribePipeline", "ScribeDelivery"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .target(
            name: "MeetingScribeKit",
            dependencies: ["ScribeCore", "ScribeAudio", "ScribeTranscribe", "ScribePipeline", "ScribeDelivery"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "MeetingScribeKitTests",
            dependencies: ["MeetingScribeKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "MeetingScribe",
            dependencies: ["MeetingScribeKit", "ScribeCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
