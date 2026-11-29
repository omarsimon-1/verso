# Shared build settings for macOS build and test scripts.
#
# The Command Line Tools' macOS 27.2 SDK declares SwiftUI's @State as a macro
# whose compiler plugin (SwiftUIMacros) ships only with Xcode, so with CLT alone
# we compile against the bundled macOS 26.5 SDK, where @State is still a
# property wrapper. The built app runs cleanly on macOS 27.
APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="$(cd "$APP_DIR/../.." && pwd)"
if [ -z "${SDKROOT:-}" ]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk; do
    [ -d "$sdk" ] && SDKROOT="$sdk"
  done
fi
export SDKROOT
TESTING_PLUGINS=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
