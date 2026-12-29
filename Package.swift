// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pigsty",
    platforms: [.macOS(.v15)],
    targets: [
        // The mempig and diskpig engines. No UI, fully testable.
        .target(name: "PigCore"),
        // The SwiftUI app. Use scripts/build-app.sh to get a signed .app bundle.
        .executableTarget(name: "Pigsty", dependencies: ["PigCore"]),
        .testTarget(name: "PigCoreTests", dependencies: ["PigCore"]),
        .testTarget(name: "PigstyTests", dependencies: ["Pigsty"]),
    ],
    swiftLanguageModes: [.v5]
)
