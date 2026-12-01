#!/bin/bash
# Repack an official ONNX Runtime iOS build as an XCFramework of STATIC LIBRARIES, the artifact Package.swift's
# `onnxruntime` binary target downloads (DLCT fork; SocialScoreKeeper Ship's Log #3295, #3302).
#
# Why: Microsoft ships ORT for iOS as an XCFramework of static `.framework` BUNDLES. Under Swift Package Manager,
# Xcode embeds a binary target's framework bundle into the app's Frameworks/ even when its binary is static (it
# writes a symbol-less stub binary under the vendor's Info.plist), while the code itself is linked into the app.
# App Store validation then judges that embedded bundle (1.15.1's Info.plist had no MinimumOSVersion: "Invalid
# MinimumOSVersion ... Runner.app/Frameworks/onnxruntime.framework"). An XCFramework of static LIBRARIES
# (`-library x.a -headers dir`) is linked and never embedded, so no bundle reaches the app. The library bytes are the
# vendor's, unchanged (verified below).
#
# Sources: only the official archives pinned below, each by its SHA-256, each attached to this fork's release beside
# the output it produced (the upstream URLs answer 404 since 2026-11):
#   1.15.1  pod-archive-onnxruntime-c-1.15.1.zip (Microsoft's CocoaPods archive; release ort-c-1.15.1-static-library-1)
#   1.28.0  microsoft.ml.onnxruntime.1.28.0.nupkg (NuGet.org, Microsoft.ML.OnnxRuntime 1.28.0, author-signed by
#           Microsoft Corporation and repository-signed by NuGet.org: `dotnet nuget verify --all` passes; its SHA-512
#           equals NuGet.org's catalog packageHash; release ort-1.28.0-static-library-1). Its xcframework sits in
#           runtimes/ios/native/onnxruntime.xcframework.zip; only the iOS device and Simulator slices are taken
#           (not Mac Catalyst). It is the newest official build without Microsoft's telemetry client: 1.29.0 on carry
#           it, and check_ort_library.sh refuses them (Ship's Log #3302).
#   gh release download <release> --repo DayLight-Creative-Technologies/dlct_onnxruntime --pattern '<source>'
#
# Usage: repack_ort_static_library.sh <source archive> <output dir>
# Prints the output zip and its SwiftPM checksum. Exit 1 on any mismatch.
set -euo pipefail

POD_1_15_1_SHA256="f3c88ff2a8a49101efb65f6c578dc8fa99ca6e5298ed876e42b9f171a6d99724"
NUGET_1_28_0_SHA256="769d1d3ea8ab6cd69f737c9dd4d4462aa4ad0ccfa106eaf506efc40d7bead5db"

src="${1:?usage: $0 <source archive> <output dir>}"
out_dir="${2:?usage: $0 <source archive> <output dir>}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

actual=$(shasum -a 256 "$src" | cut -d' ' -f1)
notices=()
case "$actual" in
  "$POD_1_15_1_SHA256")
    version=1.15.1
    out_name="onnxruntime-c-1.15.1-static-library.xcframework.zip"
    unzip -q "$src" -d "$work/src"
    xcf="$work/src/onnxruntime.xcframework"
    notices=(LICENSE)
    ;;
  "$NUGET_1_28_0_SHA256")
    version=1.28.0
    out_name="onnxruntime-1.28.0-static-library.xcframework.zip"
    unzip -q "$src" 'runtimes/ios/native/onnxruntime.xcframework.zip' LICENSE ThirdPartyNotices.txt -d "$work/src"
    unzip -q "$work/src/runtimes/ios/native/onnxruntime.xcframework.zip" -d "$work/src"
    xcf="$work/src/onnxruntime.xcframework"
    notices=(LICENSE ThirdPartyNotices.txt)
    ;;
  *)
    echo "source checksum $actual is not a pinned official ONNX Runtime archive" >&2; exit 1 ;;
esac

# The vendor's own version stamp must be the pinned version.
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
  stamp=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$xcf/$slice/onnxruntime.framework/Info.plist" 2>/dev/null || true)
  # The 1.15.1 pod's framework Info.plist carries no version; its archive checksum alone pins it.
  if [ -n "$stamp" ] && [ "$stamp" != "$version" ]; then echo "$slice is ORT $stamp, not $version" >&2; exit 1; fi
done

# No telemetry or network client in the vendor's libraries (check_ort_library.sh says why), before anything is packed.
bash "$(dirname "$0")/check_ort_library.sh" "$xcf/ios-arm64/onnxruntime.framework/onnxruntime" \
  "$xcf/ios-arm64_x86_64-simulator/onnxruntime.framework/onnxruntime" || { echo "the source carries a telemetry or network client" >&2; exit 1; }

# One headers directory, the vendor's headers under onnxruntime/ so `#include <onnxruntime/onnxruntime_c_api.h>`
# (Sources/onnxruntime_ffi) resolves exactly as it did against the framework. Both slices ship identical headers.
diff -r "$xcf/ios-arm64/onnxruntime.framework/Headers" "$xcf/ios-arm64_x86_64-simulator/onnxruntime.framework/Headers" >/dev/null \
  || { echo "device and simulator headers differ" >&2; exit 1; }
args=()
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
  mkdir -p "$work/$slice/lib" "$work/$slice/include/onnxruntime"
  cp "$xcf/$slice/onnxruntime.framework/onnxruntime" "$work/$slice/lib/libonnxruntime.a"
  cp "$xcf/$slice/onnxruntime.framework/Headers/"*.h "$work/$slice/include/onnxruntime/"
  file "$work/$slice/lib/libonnxruntime.a" | grep -q 'ar archive' || { echo "$slice is not a static archive" >&2; exit 1; }
  args+=(-library "$work/$slice/lib/libonnxruntime.a" -headers "$work/$slice/include")
done

# The binary target's name is `onnxruntime`, so the XCFramework must be onnxruntime.xcframework.
mkdir -p "$work/pkg"
xcodebuild -create-xcframework "${args[@]}" -output "$work/pkg/onnxruntime.xcframework" >/dev/null
for n in "${notices[@]}"; do cp "$work/src/$n" "$work/pkg/$n"; done

# The libraries in the output are byte-identical to the vendor's, and only the two iOS slices are in it.
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
  cmp "$xcf/$slice/onnxruntime.framework/onnxruntime" "$work/pkg/onnxruntime.xcframework/$slice/libonnxruntime.a" \
    || { echo "$slice library differs from the vendor's" >&2; exit 1; }
done
slices=$(find "$work/pkg/onnxruntime.xcframework" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort | tr '\n' ' ')
[ "$slices" = "ios-arm64 ios-arm64_x86_64-simulator " ] || { echo "unexpected slices: $slices" >&2; exit 1; }
if find "$work/pkg/onnxruntime.xcframework" -name '*.framework' | grep -q .; then
  echo "the output still holds a .framework bundle" >&2; exit 1
fi

mkdir -p "$out_dir"
out_dir=$(cd "$out_dir" && pwd)
rm -f "$out_dir/$out_name"
(cd "$work/pkg" && zip -q -r -X "$out_dir/$out_name" onnxruntime.xcframework "${notices[@]}")
echo "$out_dir/$out_name"
echo "checksum: $(cd "$work/pkg" && swift package compute-checksum "$out_dir/$out_name")"
