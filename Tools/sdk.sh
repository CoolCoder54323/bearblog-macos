# Sourced by build.sh and check.sh. Sets and exports SDKROOT, and sets SDK and SWIFTC.
#
# The newest SDK needs Xcode's SwiftUI macro plugin (@State, @Environment...). With only the Command Line
# Tools installed that plugin is missing, so fall back to the newest older SDK that compiles without it.
# Override with SDK=/path/to/MacOSX.sdk.
if [[ -z "${SDK:-}" ]]; then
  sdk_works() {
    echo 'import SwiftUI; struct T: View { @State var x = 0; var body: some View { Text("") } }' \
      | xcrun swiftc -typecheck -sdk "$1" -parse-as-library - >/dev/null 2>&1
  }
  SDK="$(xcrun --sdk macosx --show-sdk-path)"
  if ! sdk_works "$SDK"; then
    for cand in $(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX2*.*.sdk 2>/dev/null | sort -rV) \
                /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
      if sdk_works "$cand"; then
        echo "▸ Default SDK needs Xcode's SwiftUI macros; using $(basename "$cand")"
        SDK="$cand"; break
      fi
    done
  fi
fi
SWIFTC="$(xcrun --sdk macosx --find swiftc)"
# Without SDKROOT the linker stamps the binary with the deployment target as its SDK version (14.0),
# and macOS then runs the app in its old-design compatibility mode (no Liquid Glass, glitchy sidebar).
export SDKROOT="$SDK"
