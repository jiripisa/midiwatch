// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MidiWatch",
    platforms: [
        .macOS(.v27)
    ],
    products: [
        // The macOS app (bundle assembled by build.sh — see development_workflow.md §2).
        .executable(name: "MidiWatch", targets: ["MidiWatch"]),
        // App logic without UI — what `swift test` covers.
        .library(name: "MidiWatchCore", targets: ["MidiWatchCore"]),
    ],
    dependencies: [
        // Auto-update: the standard updater for apps outside the App Store;
        // EdDSA-signed appcast on GitHub Pages.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4"),
    ],
    targets: [
        .target(
            name: "MidiWatchCore",
            path: "Sources/MidiWatchCore"
        ),
        .target(
            name: "MidiWatchCapture",
            dependencies: ["MidiWatchCore"],
            path: "Sources/MidiWatchCapture"
        ),
        .target(
            name: "MidiWatchLayout",
            dependencies: ["MidiWatchCore"],
            path: "Sources/MidiWatchLayout"
        ),
        .executableTarget(
            name: "MidiWatch",
            dependencies: [
                "MidiWatchCore",
                "MidiWatchCapture",
                "MidiWatchLayout",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/MidiWatch",
            linkerSettings: [
                // Embedded frameworks ship in Contents/Frameworks (build.sh).
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .testTarget(
            name: "MidiWatchCoreTests",
            dependencies: ["MidiWatchCore"],
            path: "Tests/MidiWatchCoreTests"
        ),
        .testTarget(
            name: "MidiWatchCaptureTests",
            dependencies: ["MidiWatchCapture", "MidiWatchCore"],
            path: "Tests/MidiWatchCaptureTests"
        ),
        .testTarget(
            name: "MidiWatchLayoutTests",
            dependencies: ["MidiWatchLayout", "MidiWatchCore"],
            path: "Tests/MidiWatchLayoutTests"
        ),
        .testTarget(
            name: "MidiWatchTests",
            dependencies: ["MidiWatch", "MidiWatchCore", "MidiWatchLayout"],
            path: "Tests/MidiWatchTests"
        ),
    ]
)
