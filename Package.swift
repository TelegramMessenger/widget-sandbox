// swift-tools-version:5.9
import PackageDescription

// The macOS integration branch runs widgets, our bundles and the trusted validator on Nova (packages/nova-engine). The
// WidgetSandbox library, the one an app links, has no JavaScript engine in it: Nova is in WidgetSandboxNova, which
// registers it at run time (`registerNovaEngine()`, `QuickJSBackend.useNovaEverywhere()`), so an app can link
// WidgetSandbox and run every widget and validator in a process of its own. This package builds no QuickJS: `.native`
// and `.boxed` stay as names on the wire between an app and its engine process, and both fail closed.
// packages/ios/Sources/CQuickJS stays for the Android, desktop and qjsc builds, which compile it.
let localCheckout = !#filePath.contains("/checkouts/")
let optimizesDebug = localCheckout && Context.environment["WIDGET_SANDBOX_DEBUG_UNOPTIMIZED"] == nil

// Nova, a JavaScript engine in Rust without `unsafe`, as a static library behind a small C interface, macOS only. Its
// xcframework is built, not committed (packages/nova-engine/README.md: Telegram for macOS builds it from its nova
// submodule, anyone else with nova-safe's build script); until it is there, SwiftPM names the missing file. Other
// systems leave the target out: SwiftPM looks for the file even when nothing depends on it.
#if os(macOS)
let nova: [Target] = [.binaryTarget(name: "NovaEngineFFI", path: "packages/nova-engine/NovaEngineFFI.xcframework")]
let novaDependencies: [Target.Dependency] = [.target(name: "NovaEngineFFI", condition: .when(platforms: [.macOS]))]
#else
let nova: [Target] = []
let novaDependencies: [Target.Dependency] = []
#endif

let package = Package(
    name: "WidgetSandbox",
    platforms: [.iOS(.v16), .macOS(.v10_13)],
    products: [
        .library(name: "WidgetSandbox", targets: ["WidgetSandbox"]),
        .library(name: "WidgetSandboxProtocol", targets: ["WidgetSandboxProtocol"]),
        .library(name: "WidgetSandboxNova", targets: ["WidgetSandboxNova"]),
        .library(name: "WidgetSandboxResources", targets: ["WidgetSandboxResources"]),
    ],
    targets: nova + [
        // Typed host -> renderer ops for in-process native renderers; no dependencies.
        .target(
            name: "WidgetSandboxProtocol",
            path: "packages/ios/Sources/WidgetSandboxProtocol"
        ),
        .target(
            name: "WidgetSandbox",
            dependencies: ["WidgetSandboxProtocol"],
            path: "packages/ios/Sources/WidgetSandbox",
            // Relative dates on Linux and Windows are worded by the ICU that Foundation ships there.
            linkerSettings: [.linkedLibrary("_FoundationICU", .when(platforms: [.linux, .windows, .android]))]
        ),
        .target(
            name: "WidgetSandboxResources",
            path: "packages/ios/Sources/WidgetSandboxResources",
            resources: [.copy("WidgetJS")]
        ),
        // Nova behind WidgetSandbox's engine interface; registers only when `registerNovaEngine()` is called.
        .target(
            name: "WidgetSandboxNova",
            dependencies: ["WidgetSandbox", "WidgetSandboxResources"] + novaDependencies,
            path: "packages/ios/Sources/WidgetSandboxNova"
        ),
        .testTarget(
            name: "WidgetSandboxTests",
            dependencies: ["WidgetSandbox", "WidgetSandboxNova"],
            path: "packages/ios/Tests/WidgetSandboxTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)

if optimizesDebug {
    for target in package.targets where target.type == .regular {
        target.swiftSettings = (target.swiftSettings ?? []) + [.unsafeFlags(["-O"], .when(configuration: .debug))]
    }
}
