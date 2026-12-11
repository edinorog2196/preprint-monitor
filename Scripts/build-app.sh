#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
configuration="${1:-release}"
bundle_name="$(/usr/libexec/PlistBuddy -c 'Print CFBundleDisplayName' Resources/Info.plist)"
read -r -a architectures <<< "${MONITOR_ARCHS:-$(uname -m)}"
binaries=()
for architecture in "${architectures[@]}"; do
    Scripts/swiftpm.sh build -c "$configuration" --arch "$architecture"
    bin="$(Scripts/swiftpm.sh build -c "$configuration" --arch "$architecture" --show-bin-path)"
    binaries+=("$bin/ArxivMonitor")
done
staging="$(mktemp -d "$root/.build/app.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/$bundle_name.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$root/dist"
if [[ "${#binaries[@]}" == 1 ]]; then
    install -m 755 "${binaries[0]}" "$contents/MacOS/ArxivMonitor"
else
    lipo -create "${binaries[@]}" -output "$contents/MacOS/ArxivMonitor"
    chmod 755 "$contents/MacOS/ArxivMonitor"
fi
if [[ "${MONITOR_STRIP:-0}" == 1 ]]; then strip -S -x "$contents/MacOS/ArxivMonitor"; fi
install -m 644 Resources/Info.plist "$contents/Info.plist"
for resource in PersonalDefaults.json Publications.json; do
    if [[ -f "Resources/$resource" ]]; then install -m 644 "Resources/$resource" "$contents/Resources/$resource"; fi
done
install -m 644 Resources/AppIcon.icns "$contents/Resources/AppIcon.icns"
if [[ -f LICENSE ]]; then install -m 644 LICENSE "$contents/Resources/LICENSE"; fi
cp -RX Resources/Abstract "$contents/Resources/Abstract"
codesign --force --sign - "$app"
destination="$root/dist/$bundle_name.app"
if [[ -e "$destination" ]]; then mv "$destination" "$staging/Previous.app"; fi
mv "$app" "$destination"
printf '%s\n' "$destination"
