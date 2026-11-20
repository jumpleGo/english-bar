// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EnglishBar",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(
            name: "EnglishBarCore",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "EnglishBar",
            dependencies: ["EnglishBarCore"],
            resources: [.copy("Resources/kokoro_tts.py"), .copy("Resources/chrome_cookies.py")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "EnglishBarCoreTests",
            dependencies: ["EnglishBarCore"]
        ),
    ]
)
