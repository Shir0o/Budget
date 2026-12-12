#!/usr/bin/env bash
# Build the budget-mcp CLI for macOS and place it in a built Budget.app.
#
# `dart build cli` (not `dart compile exe`) is deliberate: budget_store uses
# sqlite3's native assets, so the result is a bundle with a launcher in bin/ and
# SQLCipher + the AOT snapshot in lib/. The launcher looks for ../lib, so the
# libraries go in Contents/lib while the launcher goes in Contents/MacOS.
set -euo pipefail

app_path="${1:?usage: tool/bundle_macos_mcp.sh <Budget.app> [output-dir]}"
output="${2:-${RUNNER_TEMP:-/tmp}/budget-mcp-cli}"
target_os="${MCP_BUILD_TARGET_OS:-macos}"
lib_ext="dylib"
if [[ "$target_os" == "linux" ]]; then lib_ext="so"; fi

if [[ ! -d "$app_path/Contents/MacOS" ]]; then
  echo "::error::Not a macOS app bundle: $app_path" >&2
  exit 1
fi

rm -rf "$output"
dart build cli \
  --target=packages/budget_mcp/bin/budget_mcp.dart \
  --output="$output" \
  --target-os="$target_os"

built="$output/bundle"
launcher="$built/bin/budget_mcp"
if [[ ! -x "$launcher" && -x "$built/bin/budget-mcp" ]]; then launcher="$built/bin/budget-mcp"; fi
if [[ ! -x "$launcher" ]]; then
  echo "::error::budget-mcp launcher was not built in $built/bin" >&2
  exit 1
fi
if [[ ! -d "$built/lib" ]]; then
  echo "::error::budget-mcp native library folder is missing at $built/lib" >&2
  find "$built" -maxdepth 2 -print >&2
  exit 1
fi
if ! ls -A "$built/lib" | read -r _; then
  echo "::error::budget-mcp native library folder is empty at $built/lib" >&2
  find "$built" -maxdepth 2 -print >&2
  exit 1
fi

# Keep the app's public command at the path client_config.dart already points
# at: Contents/MacOS/budget-mcp. The launcher's ../lib lookup then finds
# Contents/lib.
install -m 0755 "$launcher" "$app_path/Contents/MacOS/budget-mcp"
rm -rf "$app_path/Contents/lib"
mkdir -p "$app_path/Contents/lib"
cp -R "$built/lib/." "$app_path/Contents/lib/"

# The Dart CLI launcher loads ../lib/libdartaot<basename>.<ext> and the app's
# executable is budget-mcp (hyphen), while the build output is budget_mcp
# (underscore). Give the snapshot the matching name.
aot=""
for candidate in "$app_path"/Contents/lib/libdartaot*."$lib_ext"; do
  if [[ -f "$candidate" ]]; then aot="$candidate"; break; fi
done
if [[ -z "$aot" ]]; then
  echo "::error::No libdartaot snapshot was bundled" >&2
  find "$app_path/Contents/lib" -maxdepth 1 -print >&2
  exit 1
fi
mkdir -p "$app_path/Contents/lib"
mv -f "$aot" "$app_path/Contents/lib/libdartaotbudget-mcp.$lib_ext"

# A launcher without its AOT snapshot starts but cannot serve tools; catch the
# packaging mistake here rather than in a release.
test -f "$app_path/Contents/lib/libdartaotbudget-mcp.$lib_ext"
compgen -G "$app_path/Contents/lib/libsqlcipher.*" >/dev/null

echo "Bundled budget-mcp and native libraries into $app_path"
