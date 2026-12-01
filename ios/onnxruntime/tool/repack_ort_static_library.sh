#!/bin/bash
# Repack ONNX Runtime's onnxruntime-c pod archive as an XCFramework of STATIC LIBRARIES, the artifact
# Package.swift's `onnxruntime` binary target downloads (DLCT fork; SocialScoreKeeper Ship's Log #3295).
#
# Why: Microsoft's pod archive is an XCFramework of static `.framework` BUNDLES. Under Swift Package Manager,
# Xcode embeds a binary target's framework bundle into the app's Frameworks/ even when its binary is static
# (it writes a symbol-less stub binary under the vendor's Info.plist), while the code itself is linked into the
# app. That vendor Info.plist has no MinimumOSVersion, so App Store validation refuses the app ("Invalid
# MinimumOSVersion ... Runner.app/Frameworks/onnxruntime.framework"). CocoaPods linked the same static framework
# and never embedded it. An XCFramework of static LIBRARIES (`-library x.a -headers dir`) is linked and never
# embedded, so no bundle reaches the app. The library bytes are the vendor's, unchanged (verified below).
#
# The source URL Microsoft published (onnxruntimepackages.z14.web.core.windows.net/pod-archive-onnxruntime-c-
# 1.15.1.zip) answers 404 since 2026-11. The source is attached to this fork's release ort-c-1.15.1-static-library-1
# beside the output it produced:
#   gh release download ort-c-1.15.1-static-library-1 --repo DayLight-Creative-Technologies/dlct_onnxruntime \
#     --pattern pod-archive-onnxruntime-c-1.15.1.zip
# Its SHA-256 is SOURCE_SHA256 (the checksum Package.swift pinned for Microsoft's URL through 1.4.3), and its
# libraries are byte-identical to a CocoaPods cache copy of the same pod extracted 2026-06-06.
#
# Usage: repack_ort_static_library.sh <pod-archive-onnxruntime-c-1.15.1.zip> <output dir>
# Prints the output zip and its SwiftPM checksum. Exit 1 on any mismatch.
set -euo pipefail

SOURCE_SHA256="f3c88ff2a8a49101efb65f6c578dc8fa99ca6e5298ed876e42b9f171a6d99724"
OUT_NAME="onnxruntime-c-1.15.1-static-library.xcframework.zip"

src="${1:?usage: $0 <pod-archive-onnxruntime-c-1.15.1.zip> <output dir>}"
out_dir="${2:?usage: $0 <pod-archive-onnxruntime-c-1.15.1.zip> <output dir>}"

actual=$(shasum -a 256 "$src" | cut -d' ' -f1)
[ "$actual" = "$SOURCE_SHA256" ] || { echo "source checksum $actual != $SOURCE_SHA256: not the pinned 1.15.1 archive" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
unzip -q "$src" -d "$work/src"
xcf="$work/src/onnxruntime.xcframework"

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
cp "$work/src/LICENSE" "$work/pkg/LICENSE"

# The libraries in the output are byte-identical to the vendor's.
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
  cmp "$xcf/$slice/onnxruntime.framework/onnxruntime" "$work/pkg/onnxruntime.xcframework/$slice/libonnxruntime.a" \
    || { echo "$slice library differs from the vendor's" >&2; exit 1; }
done
if find "$work/pkg/onnxruntime.xcframework" -name '*.framework' | grep -q .; then
  echo "the output still holds a .framework bundle" >&2; exit 1
fi

mkdir -p "$out_dir"
out_dir=$(cd "$out_dir" && pwd)
rm -f "$out_dir/$OUT_NAME"
(cd "$work/pkg" && zip -q -r -X "$out_dir/$OUT_NAME" onnxruntime.xcframework LICENSE)
echo "$out_dir/$OUT_NAME"
echo "checksum: $(cd "$work/pkg" && swift package compute-checksum "$out_dir/$OUT_NAME")"
