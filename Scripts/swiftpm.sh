#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
build="$root/.build"
mkdir -p "$build/clang-cache"
export CLANG_MODULE_CACHE_PATH="$build/clang-cache"
export SWIFT_MODULE_CACHE_PATH="$build/clang-cache"

developer="$(xcode-select -p)"
includes="$developer/usr/include/swift"
manifest="$developer/usr/lib/swift/pm/ManifestAPI"
module_name="$(uname -m)-apple-macos"
arguments=(--manifest-cache none --disable-sandbox)
manifest_fix=()
compile_fix=()

# Some CLT upgrades leave an older private SwiftPM interface beside the current public one.
public_interface="$manifest/PackageDescription.swiftmodule/$module_name.swiftinterface"
private_interface="$manifest/PackageDescription.swiftmodule/$module_name.private.swiftinterface"
if [[ -f "$public_interface" && -f "$private_interface" ]] &&
   [[ "$(sed -n '2p' "$public_interface")" != "$(sed -n '2p' "$private_interface")" ]]; then
    tools="$build/manifest-tools"
    mkdir -p "$tools/ManifestAPI/PackageDescription.swiftmodule"
    cat "$public_interface" > "$tools/ManifestAPI/PackageDescription.swiftmodule/$module_name.swiftinterface"
    ln -sf "$manifest/libPackageDescription.dylib" "$tools/ManifestAPI/libPackageDescription.dylib"
    export SWIFTPM_CUSTOM_LIBS_DIR="$tools"
fi

# Hide the duplicate module-map entry when both CLT generations are installed.
if [[ -f "$includes/module.modulemap" && -f "$includes/bridging.modulemap" ]] &&
   grep -q "module SwiftBridging" "$includes/module.modulemap" &&
   grep -q "module SwiftBridging" "$includes/bridging.modulemap"; then
    overlay="$build/bridging-overlay.yaml"
    : > "$build/empty.modulemap"
    cat > "$overlay" <<YAML
version: 0
roots:
  - type: file
    name: "$includes/bridging.modulemap"
    external-contents: "$build/empty.modulemap"
YAML
    manifest_fix=(-Xbuild-tools-swiftc -vfsoverlay -Xbuild-tools-swiftc "$overlay")
    compile_fix=(-Xswiftc -vfsoverlay -Xswiftc "$overlay")
fi

command="$1"
shift
exec swift "$command" "${arguments[@]}" ${manifest_fix[@]+"${manifest_fix[@]}"} ${compile_fix[@]+"${compile_fix[@]}"} "$@"
