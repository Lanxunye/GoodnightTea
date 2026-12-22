// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GoodnightTea",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PlayerShell", targets: ["PlayerShell"]),
        .library(name: "FeaturePlayback", targets: ["FeaturePlayback"]),
        .library(name: "FeatureWhiteNoise", targets: ["FeatureWhiteNoise"]),
        .library(name: "FeatureProps", targets: ["FeatureProps"]),
    ],
    targets: [
        .target(name: "TeaAudioCore"),
        .target(name: "TeaLibrary", dependencies: ["TeaAudioCore"]),
        .target(name: "PlayerShell", dependencies: [
            "TeaAudioCore", "TeaLibrary", "FeaturePlayback",
            "FeatureWhiteNoise", "FeatureProps",
        ]),
        .target(name: "FeaturePlayback", dependencies: ["TeaAudioCore"]),
        .target(name: "FeatureWhiteNoise", dependencies: ["TeaAudioCore"], resources: [.process("Resources")]),
        .target(name: "FeatureProps", dependencies: ["TeaAudioCore"],
                exclude: [
                    "Resources/PropSounds/GelWetSquelch.wav",
                    "Resources/PropSounds/SlimeWetSquelch.mp3",
                    "Resources/PropSounds/GelStickySqueeze.wav",
                    "Resources/PropSounds/GelStretch.wav",
                    "Resources/PropSounds/SlimeStickySqueeze.mp3",
                    "Resources/PropSounds/SlimeStretch.mp3"
                ],
                resources: [.process("Resources")]),
        .testTarget(name: "ListeningTests", dependencies: ["PlayerShell", "TeaAudioCore", "TeaLibrary", "FeaturePlayback", "FeatureProps", "FeatureWhiteNoise"]),
    ]
)
