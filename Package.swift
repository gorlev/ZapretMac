// swift-tools-version: 6.2
import PackageDescription

// ZM_UPDATE_TEST=1 (tools/update-test.sh only) compiles the hook that clicks
// through a real update. No other build has it.
let updateTest: [SwiftSetting] = Context.environment["ZM_UPDATE_TEST"] == "1" ? [.define("UPDATE_TEST")] : []

let package = Package(
    name: "ZapretMac",
    platforms: [.macOS(.v26)],
    dependencies: [
        // In-app updates. The exact version is pinned; read its changelog before raising it.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        // Rules and data logic with no SwiftUI, so tests run without the app.
        .target(name: "ZapretMacKit"),
        .executableTarget(
            name: "ZapretMac",
            dependencies: ["ZapretMacKit", .product(name: "Sparkle", package: "Sparkle")],
            // App code runs on the main thread unless you say otherwise.
            swiftSettings: [.defaultIsolation(MainActor.self)] + updateTest,
            // build.sh puts Sparkle.framework there.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // The root helper for Transparent mode, started by launchd. Foundation only.
        .executableTarget(name: "ZapretMacHelper", dependencies: ["ZapretMacKit"]),
        .testTarget(name: "ZapretMacKitTests", dependencies: ["ZapretMacKit"]),
    ]
)
