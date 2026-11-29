#!/bin/bash
# Installs the build in /Applications on THIS Mac, signed with its own Apple Development certificate.
# That signature has a Team ID, so the keychain remembers "Always Allow" across rebuilds.
# The certificate can carry a real name or e-mail: never use this copy for a release (see build-app.sh).
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
source_app="${1:-$project_root/outputs/Isla.app}"
target="/Applications/Isla.app"
stage="$(mktemp -d /tmp/isla-install.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/Isla.app"
ditto --noextattr --norsrc "$source_app" "$app"
xattr -cr "$app"
identity="$(security find-identity -v -p codesigning | awk '/"Apple Development/ {print $2; exit}')"
if [ -n "$identity" ]; then
    codesign --force --sign "$identity" "$app/Contents/Resources/MediaRemoteAdapter/libIslaMediaRemoteAdapter.dylib"
    codesign --force --sign "$identity" --entitlements "$project_root/Resources/Widget.entitlements" "$app/Contents/PlugIns/IslaWidget.appex"
    codesign --force --sign "$identity" "$app"
    echo "Signed with this Mac's Apple Development certificate."
else
    echo "No Apple Development certificate: keeping the build's signature."
fi
codesign --verify --deep --strict "$app"
pkill -9 -x Isla || true
rm -rf "$target"
ditto --noextattr --norsrc "$app" "$target"
xattr -cr "$target"
codesign --verify --deep --strict "$target"
open "$target"
echo "Installed."
