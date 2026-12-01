// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.
//
// DLCT fork: the iOS build of this FFI plugin under Swift Package Manager. It links the same ONNX Runtime
// binary the CocoaPods build links (ios/onnxruntime.podspec -> onnxruntime-objc 1.15.1 -> onnxruntime-c
// 1.15.1): Microsoft publishes no Swift package for ONNX Runtime, so the binary target is the onnxruntime-c
// 1.15.1 pod's own static library, repacked by tool/repack_ort_static_library.sh (its header says why and
// proves the bytes unchanged). Changing the version is a change to the C API the Dart bindings call
// (lib/src/bindings/), never a drop-in.

import PackageDescription

let package = Package(
    name: "onnxruntime",
    platforms: [
        // Flutter's iOS floor; the ONNX Runtime 1.15.1 binary's own minimum is 11.0.
        .iOS("13.0")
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
        // onnxruntime-c 1.15.1 as an XCFramework of static LIBRARIES (device arm64; Simulator arm64, x86_64),
        // released on this fork. Never the pod's own archive of static .framework BUNDLES: Xcode embeds a binary
        // target's framework bundle into the app even when its binary is static, and that bundle's Info.plist has
        // no MinimumOSVersion, so App Store validation refuses the app (SocialScoreKeeper Ship's Log #3295).
        // A library is linked and never embedded. The pod archive's URL answers 404 since 2026-11 as well.
        .binaryTarget(
            name: "onnxruntime",
            url: "https://github.com/DayLight-Creative-Technologies/dlct_onnxruntime/releases/download/ort-c-1.15.1-static-library-1/onnxruntime-c-1.15.1-static-library.xcframework.zip",
            checksum: "0dfa850bc1e742062f4e66d620739e1d9f885f8d1e30749841cc7bbed5fe6824"
        )
    ]
)
