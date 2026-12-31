#!/bin/zsh
# Signs the app itself; everything inside it must be signed already.
# Usage: tools/sign-app.sh <ZapretMac.app> <identity, or - for ad hoc>
#
# The root helper of an ad hoc copy trusts the app by its code hash, so no
# other code may get into the app's process. The hardened runtime keeps
# injected libraries out. It would also refuse Sparkle, which has no team in
# an ad hoc copy: library validation is off, and a library constraint allows
# exactly the Sparkle in this app instead (and macOS's own libraries).
set -euo pipefail
app=$1 identity=$2
if [[ "$identity" != - ]]; then
  # A team certificate: the helper checks the team.
  codesign --force --sign "$identity" "$app" 2>&1 | grep -v "replacing existing signature" || true
  exit 0
fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
sparkle="$app/Contents/Frameworks/Sparkle.framework"
hashes=
for arch in $(lipo -archs "$sparkle/Versions/B/Sparkle"); do
  hash=$(codesign -d -vvv --arch $arch "$sparkle" 2>&1 | sed -n 's/^CDHash=//p')
  [[ ${#hash} == 40 ]] || { echo "no code hash for Sparkle ($arch)" >&2; exit 1; }
  hashes+="<data>$(xxd -r -p <<< $hash | base64)</data>"
done
head='<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
echo "$head<key>cdhash</key><dict><key>\$in</key><array>$hashes</array></dict></dict></plist>" > "$work/libraries.plist"
# Location: the Wi-Fi network's name, for Settings > Networks.
echo "$head<key>com.apple.security.cs.disable-library-validation</key><true/><key>com.apple.security.personal-information.location</key><true/></dict></plist>" > "$work/entitlements.plist"
codesign --force --options runtime --entitlements "$work/entitlements.plist" \
  --library-constraint "$work/libraries.plist" --sign - "$app" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --strict "$app"
