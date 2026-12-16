#!/usr/bin/env bash
# Quality gates. CI runs the same script, so if this passes here it should pass there.
#
#   ./check.sh             everything below
#   ./check.sh format      formatting (swift-format, ships with the command line tools)
#   ./check.sh lint        SwiftLint              (skipped here if not installed, required in CI)
#   ./check.sh build       debug build, warnings are errors
#   ./check.sh deadcode    unused code, Periphery (skipped here if not installed, required in CI)
#   ./check.sh test        tests and the coverage minimum
#   ./check.sh fix         reformat the code in place
set -euo pipefail
cd "$(dirname "$0")"

# Minimum line coverage, in percent, of the code listed in TESTED.
MIN_COVERAGE=90
# Everything except SwiftUI views, the app entry point and the code tied to the real Keychain and web views.
TESTED=(Sources/API/*.swift Sources/Feeds/*.swift
        Sources/App/{BlogSettingsStore,DraftStore,FeedStore,LinkPolicy,MarkdownRenderer,MediaLibrary,PostEditorStore,PostListStore,StringHTML,UpdateChecker}.swift)

SWIFT_PATHS=(Sources Tests Tools/make-icon.swift)
OUT="build/check"

# Succeeds if the tool is installed. Missing tools are skipped locally but fail in CI.
have() {
  command -v "$1" >/dev/null && return 0
  if [[ -n "${CI:-}" ]]; then echo "✗ $1 is not installed"; exit 1; fi
  echo "– Skipped: $1 is not installed (CI runs it)"
  return 1
}

# The command line tools on a Mac, the Swift toolchain on Linux (where CI runs this check).
swift_format() { if command -v xcrun >/dev/null; then xcrun swift-format "$@"; else swift format "$@"; fi; }

format() {
  echo "▸ Format (swift-format)"
  swift_format lint --strict --parallel --recursive "${SWIFT_PATHS[@]}" \
    || { echo "✗ Run ./check.sh fix"; return 1; }
}

fix() { swift_format format --in-place --parallel --recursive "${SWIFT_PATHS[@]}"; }

lint() {
  echo "▸ Lint (SwiftLint)"
  have swiftlint || return 0
  swiftlint lint --strict --quiet
}

build() {
  echo "▸ Build (warnings as errors)"
  rm -rf "$OUT/index"
  SWIFT_FLAGS="-warnings-as-errors -index-store-path $OUT/index" ./build.sh
}

deadcode() {
  echo "▸ Unused code (Periphery)"
  have periphery || return 0
  [[ -d "$OUT/index" ]] || build
  # Periphery wants every key present, even the empty ones.
  cat > "$OUT/periphery.json" <<JSON
{
  "indexstores": ["$OUT/index"],
  "test_targets": [], "plists": [], "xibs": [], "xcdatamodels": [], "xcmappingmodels": []
}
JSON
  periphery scan --generic-project-config "$OUT/periphery.json" --strict --quiet
}

test_() {
  echo "▸ Test"
  source Tools/sdk.sh
  local developer frameworks libraries plugins dir="$OUT/tests"
  developer="$(xcode-select -p)"
  # Swift Testing lives in different places in Xcode and in the Command Line Tools.
  if [[ -d "$developer/Platforms/MacOSX.platform" ]]; then
    frameworks="$developer/Platforms/MacOSX.platform/Developer/Library/Frameworks"
    libraries="$developer/Platforms/MacOSX.platform/Developer/usr/lib"
  else
    frameworks="$developer/Library/Developer/Frameworks"
    libraries="$developer/Library/Developer/usr/lib"
  fi
  plugins="$(dirname "$SWIFTC")/../lib/swift/host/plugins/testing"

  rm -rf "$dir"; mkdir -p "$dir"
  "$SWIFTC" -sdk "$SDK" -swift-version 6 -parse-as-library -module-name BearBlogTests -Onone -g -DDEBUG \
    -warnings-as-errors -target "$(uname -m)-apple-macos14.0" \
    -F "$frameworks" -framework Testing -plugin-path "$plugins" \
    -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$libraries" \
    -profile-generate -profile-coverage-mapping \
    "${TESTED[@]}" Tests/*.swift -o "$dir/tests"
  cp Resources/markdown.js "$dir/"   # Bundle.main of a command line tool is its own folder

  LLVM_PROFILE_FILE="$dir/tests.profraw" "$dir/tests"

  echo "▸ Coverage (minimum $MIN_COVERAGE%)"
  xcrun llvm-profdata merge -sparse "$dir/tests.profraw" -o "$dir/tests.profdata"
  xcrun llvm-cov export -summary-only -instr-profile "$dir/tests.profdata" "$dir/tests" "${TESTED[@]}" > "$dir/coverage.json"
  python3 - "$dir/coverage.json" "$MIN_COVERAGE" <<'PY'
import json, os, sys
report = json.load(open(sys.argv[1]))["data"][0]
minimum = float(sys.argv[2])
for file in report["files"]:
    print(f"  {file['summary']['lines']['percent']:5.1f}%  {os.path.relpath(file['filename'])}")
total = report["totals"]["lines"]["percent"]
print(f"  {total:5.1f}%  total")
if total < minimum:
    sys.exit(f"✗ Coverage is below {minimum:g}%")
PY
}

case "${1:-all}" in
  all) format; lint; build; deadcode; test_; echo "✓ All checks passed" ;;
  test) test_ ;;
  format|lint|build|deadcode|fix) "$1" ;;
  *) sed -n '2,11p' "$0"; exit 2 ;;
esac
