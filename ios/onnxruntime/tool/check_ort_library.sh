#!/bin/bash
# Refuse an ONNX Runtime static library that carries a telemetry or network client (DLCT fork; SocialScoreKeeper
# Ship's Log #3302).
#
# Why: this library runs one thing in SocialScoreKeeper, the on-device moderation of children's-app photo uploads.
# Official ORT iOS builds quietly gained Microsoft's telemetry client: from 1.29.0 they carry the 1DS Events SDK
# (the OneCollector endpoint mobile.events.data.microsoft.com, Network.framework path monitoring and an SQLite
# offline store). 1.29.0 and 1.30.0 compile SQLite in (no sqlite3_ import, so only the markers and the nw_/NSURLSession
# imports catch them); 1.31.1 and 1.32.0 also name onnxruntime/core/platform/telemetry_1ds.cc and import SQLite and
# zlib from the system. None of it is needed to classify an image, and no off switch is verifiable without the
# upstream source. A library that holds any of it is
# not packed, released or built.
#
# Refused, per architecture slice of each library given:
#   * a telemetry marker in its bytes: TELEMETRY_MARKERS (the collector host, the OneCollector path, the 1DS
#     namespace as C++ mangles it, the telemetry source file);
#   * an undefined (imported) symbol of a family ORT has no business calling: FORBIDDEN_IMPORTS (SQLite, zlib
#     compression, Network.framework, CFNetwork/CFSocket, NSURLSession/NSURLConnection/NSURLRequest, BSD sockets and
#     name resolution). Imported means undefined in a member AND defined by no member, so a library that bundles and
#     defines its own copy of a symbol is not refused for calling it.
#
# --app <dir> judges a built app instead: every Mach-O file under <dir> (told by its magic number) must hold none of
# TELEMETRY_MARKERS (imports are not judged there: an app legitimately uses SQLite and the network). One marker list
# judges both, and SocialScoreKeeper's release-archive probe pins its own copy equal to this one.
#
# Usage: check_ort_library.sh <static library or .xcframework> [...]
#        check_ort_library.sh --app <directory>
# Exit 0 every slice (or Mach-O file) is clean · 1 a finding (each named) · 2 could not verify (no input, unreadable,
# not a Mach-O static library, no slice or no Mach-O file found, nm or lipo missing).
set -u

TELEMETRY_MARKERS=(
  "events.data.microsoft.com"
  "OneCollector"
  "Microsoft12Applications6Events"
  "telemetry_1ds"
)
FORBIDDEN_IMPORTS='^_(sqlite3_|deflate|inflate|compress|nw_|CFHTTP|CFNetwork|CFReadStreamCreateForHTTPRequest|CFStreamCreatePairWithSocket|CFSocket)|^_(socket|connect|getaddrinfo|gethostbyname)$|^_OBJC_CLASS_\$_NSURL(Session|Connection|Request)'

if [ "${1:-}" = "--app" ]; then
  app="${2:-}"
  [ -d "$app" ] || { echo "COULD NOT VERIFY — --app needs an existing directory, got '$app'"; exit 2; }
  binaries=0
  findings=0
  while IFS= read -r -d '' f; do
    magic=$(head -c 4 "$f" 2>/dev/null | xxd -p) || { echo "COULD NOT VERIFY — cannot read $f"; exit 2; }
    case "$magic" in cffaedfe|cefaedfe|feedfacf|feedface|cafebabe|cafebabf) ;; *) continue ;; esac
    [ -r "$f" ] || { echo "COULD NOT VERIFY — cannot read $f"; exit 2; }
    binaries=$((binaries + 1))
    for marker in "${TELEMETRY_MARKERS[@]}"; do
      if LC_ALL=C grep -a -q -F "$marker" "$f"; then
        echo "FINDING — $f: telemetry marker \"$marker\""
        findings=$((findings + 1))
      fi
    done
  done < <(find "$app" -type f -print0)
  [ "$binaries" -ge 1 ] || { echo "COULD NOT VERIFY — no Mach-O file under $app"; exit 2; }
  if [ "$findings" -gt 0 ]; then
    echo "FAIL — $findings telemetry marker(s) in the app's binaries (Ship's Log #3302)"; exit 1
  fi
  echo "PASS — $binaries Mach-O file(s) under $app: no telemetry marker"
  exit 0
fi

[ "$#" -ge 1 ] || { echo "COULD NOT VERIFY — usage: $0 <static library or .xcframework> [...]"; exit 2; }
command -v nm >/dev/null && command -v lipo >/dev/null || { echo "COULD NOT VERIFY — nm and lipo are required"; exit 2; }

libs=()
for input in "$@"; do
  if [ -d "$input" ]; then
    while IFS= read -r f; do libs+=("$f"); done < <(find "$input" -type f \( -name '*.a' -o -path '*.framework/onnxruntime' \) | sort)
  elif [ -f "$input" ]; then
    libs+=("$input")
  else
    echo "COULD NOT VERIFY — $input does not exist"; exit 2
  fi
done
[ "${#libs[@]}" -ge 1 ] || { echo "COULD NOT VERIFY — no library found in: $*"; exit 2; }

findings=0
slices=0
for lib in "${libs[@]}"; do
  archs=$(lipo -archs "$lib" 2>/dev/null) || { echo "COULD NOT VERIFY — $lib is not a Mach-O library"; exit 2; }
  file "$lib" | grep -q 'ar archive' || { echo "COULD NOT VERIFY — $lib is not a static archive"; exit 2; }
  for marker in "${TELEMETRY_MARKERS[@]}"; do
    if LC_ALL=C grep -a -q -F "$marker" "$lib"; then
      echo "FINDING — $lib: telemetry marker \"$marker\""
      findings=$((findings + 1))
    fi
  done
  for arch in $archs; do
    slices=$((slices + 1))
    # A slice nm cannot read is not a clean slice.
    undefined=$(nm -u -arch "$arch" "$lib" 2>/dev/null) || { echo "COULD NOT VERIFY — nm cannot read $lib [$arch]"; exit 2; }
    defined=$(nm -g -U -j -arch "$arch" "$lib" 2>/dev/null) || { echo "COULD NOT VERIFY — nm cannot read $lib [$arch]"; exit 2; }
    # Imported = undefined in some member AND defined by no member: what the app must supply at link time.
    imports=$(comm -23 <(echo "$undefined" | awk 'NF==1 && $1 !~ /:$/ {print $1}' | sort -u) \
                       <(echo "$defined" | awk 'NF==1 && $1 !~ /:$/ {print $1}' | sort -u) | grep -E "$FORBIDDEN_IMPORTS")
    if [ -n "$imports" ]; then
      echo "FINDING — $lib [$arch]: imports $(echo "$imports" | wc -l | tr -d ' ') forbidden symbol(s), e.g. $(echo "$imports" | head -3 | tr '\n' ' ')"
      findings=$((findings + 1))
    fi
  done
done

if [ "$findings" -gt 0 ]; then
  echo "FAIL — $findings telemetry or network finding(s) in ${#libs[@]} ONNX Runtime librar(y/ies): it is not packed, released or built (Ship's Log #3302)"
  exit 1
fi
echo "PASS — ${#libs[@]} ONNX Runtime librar(y/ies), $slices slice(s): no telemetry marker, no SQLite, zlib, socket or network import"
