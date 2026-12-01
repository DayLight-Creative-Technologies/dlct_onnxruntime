#!/bin/bash
# The own test of check_ort_library.sh: it refuses each telemetry signal ALONE and passes what is clean, on tiny
# static libraries compiled here for the iOS device and Simulator (each library holds exactly one signal, so no check
# can hide behind another). With ORT_REFUSED_LIBRARY=<an ORT library or .xcframework known to carry telemetry> it
# also proves the real artifact is refused (CI passes the 1.32.0 release, NOT ADOPTED: SocialScoreKeeper #3302).
#
# Run: bash ios/onnxruntime/tool/test_check_ort_library.sh   (exit 0 pass · 1 a case failed · 2 could not run)
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
CHECK="${CHECK_ORT_LIBRARY:-$HERE/check_ort_library.sh}"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
command -v xcrun >/dev/null || { echo "COULD NOT RUN — xcrun is required"; exit 2; }
fails=0
cases=0

# lib <name> <C source>: a static library with an arm64 device slice and an arm64 Simulator slice, in an xcframework.
lib() {
  local name="$1" src="$2" d="$TMP/$1"
  mkdir -p "$d/dev" "$d/sim"
  printf '%s\n' "$src" > "$d/x.c"
  xcrun --sdk iphoneos clang -c -arch arm64 -miphoneos-version-min=15.1 "$d/x.c" -o "$d/dev/x.o" || exit 2
  xcrun --sdk iphonesimulator clang -c -arch arm64 -mios-simulator-version-min=15.1 "$d/x.c" -o "$d/sim/x.o" || exit 2
  xcrun ar rcs "$d/dev/libonnxruntime.a" "$d/dev/x.o" && xcrun ar rcs "$d/sim/libonnxruntime.a" "$d/sim/x.o" || exit 2
  xcodebuild -create-xcframework -library "$d/dev/libonnxruntime.a" -library "$d/sim/libonnxruntime.a" \
    -output "$d/onnxruntime.xcframework" >/dev/null || exit 2
  echo "$d/onnxruntime.xcframework"
}
# expect <label> <exit> <needle or ""> <inputs...>
expect() {
  local label="$1" want="$2" needle="$3"; shift 3
  cases=$((cases + 1))
  out=$(bash "$CHECK" "$@" 2>&1); rc=$?
  if [ "$rc" != "$want" ] || { [ -n "$needle" ] && ! grep -qF -- "$needle" <<<"$out"; }; then
    echo "FAIL: $label (exit $rc, wanted $want; needle: $needle)"; echo "$out" | sed 's/^/      /'
    fails=$((fails + 1))
  fi
}

CLEAN=$(lib clean 'int ort_like_kernel(int x) { return x * 2; }')
# One member defines deflate, ANOTHER member calls it: undefined in the caller's object, defined in the archive, so
# it is internal, not an import, and passes (an ORT that bundles its own zlib is not refused for that).
SELF_DEFLATE=$(lib self_deflate 'int deflate(int x) { return x + 1; }')
mkdir -p "$TMP/self_deflate/caller"
printf '%s\n' 'extern int deflate(int); int user(int x) { return deflate(x); }' > "$TMP/self_deflate/caller/y.c"
for side in dev:iphoneos:-miphoneos-version-min=15.1 sim:iphonesimulator:-mios-simulator-version-min=15.1; do
  IFS=: read -r dir sdk minflag <<<"$side"
  xcrun --sdk "$sdk" clang -c -arch arm64 "$minflag" "$TMP/self_deflate/caller/y.c" -o "$TMP/self_deflate/$dir/y.o" || exit 2
  xcrun ar rcs "$TMP/self_deflate/$dir/libonnxruntime.a" "$TMP/self_deflate/$dir/x.o" "$TMP/self_deflate/$dir/y.o" || exit 2
done
rm -rf "$SELF_DEFLATE"
xcodebuild -create-xcframework -library "$TMP/self_deflate/dev/libonnxruntime.a" \
  -library "$TMP/self_deflate/sim/libonnxruntime.a" -output "$SELF_DEFLATE" >/dev/null || exit 2
nm -u -arch arm64 "$TMP/self_deflate/dev/libonnxruntime.a" | grep -q '_deflate$' \
  || { echo "COULD NOT RUN — the self_deflate fixture does not hold deflate undefined in a member"; exit 2; }
SQLITE=$(lib sqlite 'extern int sqlite3_open(const char *, void **); int f(void) { return sqlite3_open("x", 0); }')
ZLIB=$(lib zlib 'extern int deflateInit2_(void *, int, int, int, int, int, const char *, int); int f(void) { return deflateInit2_(0,0,0,0,0,0,0,0); }')
NW=$(lib nw 'extern void *nw_path_monitor_create(void); void *f(void) { return nw_path_monitor_create(); }')
URLSESSION=$(lib urlsession 'extern char OBJC_CLASS_$_NSURLSession; void *f(void) { return &OBJC_CLASS_$_NSURLSession; }')
HOST=$(lib host 'const char *collector = "https://mobile.events.data.microsoft.com/x"; const char *f(void) { return collector; }')
COLLECTOR=$(lib collector 'const char *path = "/OneCollector/1.0"; const char *f(void) { return path; }')
ONEDS=$(lib oneds 'const char *t = "N9Microsoft12Applications6Events11ILogManagerE"; const char *f(void) { return t; }')
SOURCE=$(lib source 'const char *s = "/onnxruntime/core/platform/telemetry_1ds.cc"; const char *f(void) { return s; }')

expect "a clean library passes" 0 "PASS — 2 ONNX Runtime librar" "$CLEAN"
expect "a library that defines the deflate it calls passes (internal, not imported)" 0 "PASS" "$SELF_DEFLATE"
expect "an SQLite import is refused" 1 "_sqlite3_open" "$SQLITE"
expect "a zlib import is refused" 1 "_deflateInit2_" "$ZLIB"
expect "a Network.framework import is refused" 1 "_nw_path_monitor_create" "$NW"
expect "an NSURLSession import is refused" 1 'NSURLSession' "$URLSESSION"
expect "the collector host is refused" 1 'marker "events.data.microsoft.com"' "$HOST"
expect "the OneCollector path is refused" 1 'marker "OneCollector"' "$COLLECTOR"
expect "the 1DS namespace is refused" 1 'marker "Microsoft12Applications6Events"' "$ONEDS"
expect "the telemetry source file is refused" 1 'marker "telemetry_1ds"' "$SOURCE"
expect "one bad library among clean ones fails the run" 1 "FAIL — " "$CLEAN" "$SQLITE"
expect "a single slice library is judged" 1 "_nw_path_monitor_create" "$TMP/nw/dev/libonnxruntime.a"
expect "no argument is could-not-verify" 2 "COULD NOT VERIFY"
expect "a missing path is could-not-verify" 2 "does not exist" "$TMP/absent"
printf 'not a library' > "$TMP/text.a"
expect "a file that is not a Mach-O library is could-not-verify" 2 "COULD NOT VERIFY" "$TMP/text.a"
xcrun --sdk iphoneos clang -dynamiclib -arch arm64 -miphoneos-version-min=15.1 "$TMP/clean/x.c" -o "$TMP/libdyn.a" || exit 2
expect "a Mach-O that is not a static archive (a dylib) is could-not-verify" 2 "not a static archive" "$TMP/libdyn.a"
mkdir -p "$TMP/empty"
expect "a directory with no library is could-not-verify" 2 "no library found" "$TMP/empty"

if [ -n "${ORT_REFUSED_LIBRARY:-}" ]; then
  expect "the real telemetry-carrying ORT artifact is refused" 1 "telemetry marker" "$ORT_REFUSED_LIBRARY"
fi

if [ "$fails" -gt 0 ]; then echo "FAIL — $fails of $cases check_ort_library case(s)"; exit 1; fi
echo "PASS — $cases check_ort_library cases: each telemetry marker and each forbidden import family is refused alone, a self-defined symbol is not an import, one bad library fails the run, and every unreadable input is could-not-verify$([ -n "${ORT_REFUSED_LIBRARY:-}" ] && echo ', and the real telemetry-carrying artifact is refused')"
