// swift-tools-version: 6.2

import Foundation
import PackageDescription

let vocalModelPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Sources/Volna/Resources/VocalModel")
    .path

var volnaResources: [Resource] = []
if FileManager.default.fileExists(atPath: vocalModelPath) {
    // Core ML package shipped as a plain folder and compiled on the device
    // (see VocalSeparator). Not in git: run tools/convert_vocal_model.sh first.
    volnaResources.append(.copy("Resources/VocalModel"))
}

let package = Package(
    name: "Volna",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "Volna", targets: ["Volna"]),
        .library(name: "VolnaWidget", targets: ["VolnaWidget"]),
        .executable(name: "VolnaMac", targets: ["VolnaMac"]),
        .executable(name: "VolnaIOS", targets: ["VolnaIOS"]),
    ],
    targets: [
        .target(
            name: "Volna",
            resources: volnaResources,
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "VolnaWidget",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "VolnaMac",
            dependencies: ["Volna"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "VolnaIOS",
            dependencies: ["Volna"],
            swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-parse-as-library"])]
        ),
    ]
)
