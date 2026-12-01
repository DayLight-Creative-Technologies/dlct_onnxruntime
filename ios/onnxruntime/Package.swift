// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
// DLCT fork: the iOS build of this FFI plugin, Swift Package Manager only (CocoaPods support was retired in
// 1.4.4). It links ONNX Runtime 1.28.0, the official NuGet package's (Microsoft.ML.OnnxRuntime 1.28.0) static
// iOS libraries, repacked by tool/repack_ort_static_library.sh into an XCFramework of static libraries released
// on this fork (its header says why and proves the bytes unchanged; the signed source package is attached to the
// same release). 1.28.0 is the newest official build without Microsoft's telemetry client, which 1.29.0 on carry;
// tool/check_ort_library.sh refuses a library that holds it (SocialScoreKeeper Ship's Log #3302). Changing the version is a change to the runtime behind the C API the Dart bindings call
// (lib/src/bindings/, which ask for API version 14): never a drop-in. SocialScoreKeeper ships a new runtime only
// with its moderation equivalence proof (scripts/check_ort_equivalence.py, Ship's Log #3302).

import PackageDescription

let package = Package(
    name: "onnxruntime",
    platforms: [
        // The ONNX Runtime 1.28.0 binary's own minimum (its framework Info.plist's MinimumOSVersion).
        .iOS("15.1")
    ],
    products: [
        .library(name: "onnxruntime", targets: ["onnxruntime_ffi"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "onnxruntime_ffi",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                "onnxruntime"
            ]
        ),
        // ONNX Runtime 1.28.0 as an XCFramework of static LIBRARIES (device arm64; Simulator arm64, x86_64),
        // released on this fork. Never the vendor's XCFramework of static .framework BUNDLES: Xcode embeds a binary
        // target's framework bundle into the app even when its binary is static, and App Store validation judges
        // that embedded bundle (1.15.1's had no MinimumOSVersion, so validation refused the app: SocialScoreKeeper
        // Ship's Log #3295). A library is linked and never embedded.
        .binaryTarget(
            name: "onnxruntime",
            url: "https://github.com/DayLight-Creative-Technologies/dlct_onnxruntime/releases/download/ort-1.28.0-static-library-1/onnxruntime-1.28.0-static-library.xcframework.zip",
            checksum: "7b24d83191d09f235fe4b84e8a103f5864e4031052793caa54456f8118a2eea6"
        )
    ]
)
