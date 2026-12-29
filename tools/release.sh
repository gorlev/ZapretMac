#!/bin/zsh
# Builds the downloadable copies of ZapretMac: ad hoc signed (no developer
# certificate, so no personal name), for Apple silicon, Intel, and both, each
# as a disk image with an Applications shortcut, plus a zip of each.
# Also writes appcast.xml, the signed feed that installed copies update from.
# Usage: tools/release.sh            -> ~/Library/Developer/ZapretMac/dist
#        SPARKLE_KEY_FILE=<file> tools/release.sh   the release key from a file
#                                                   instead of the login keychain
# Upload everything in dist/ to the GitHub release v<version>, appcast.xml too.
# Uses build slot 9, so your own installed app is untouched.
set -euo pipefail
here=${0:A:h}
repo=${here:h}
dist="$HOME/Library/Developer/ZapretMac/dist"
slot=9
built="$HOME/Library/Developer/ZapretMac/slot-$slot/ZapretMac.app"
version=$(sed -n 's|.*<key>CFBundleShortVersionString</key><string>\([^<]*\)</string>.*|\1|p' "$repo/Info.plist.in")

# The release key. Its public half is SUPublicEDKey in Info.plist.in; the
# private half stays in the login keychain (account "zapretmac") or a file.
account=zapretmac
swift package --package-path "$repo" --scratch-path "$HOME/Library/Developer/ZapretMac/build-$slot" resolve >/dev/null
tools="$HOME/Library/Developer/ZapretMac/build-$slot/artifacts/sparkle/Sparkle/bin"
public=$(plutil -extract SUPublicEDKey raw "$repo/Info.plist.in" 2>/dev/null || true)
if [[ -z "$public" ]]; then
  cat <<EOF
release stopped: SUPublicEDKey in Info.plist.in is empty, so no copy could check an update.
Do this once:
  1. $tools/generate_keys --account $account
  2. Back up the private key somewhere safe, outside this repo:
     $tools/generate_keys --account $account -x <backup file>
  3. Paste the public key it printed into SUPublicEDKey in Info.plist.in, and commit.
EOF
  exit 1
fi
if [[ -n "${SPARKLE_KEY_FILE:-}" ]]; then
  [[ -f "$SPARKLE_KEY_FILE" ]] || { echo "release stopped: SPARKLE_KEY_FILE is not a file: $SPARKLE_KEY_FILE"; exit 1; }
  signing=(--ed-key-file "$SPARKLE_KEY_FILE")
  mine=$(swift "$here/update_key.swift" public "$SPARKLE_KEY_FILE") || { echo "release stopped: the key file cannot be read"; exit 1; }
else
  signing=(--account $account)
  mine=$("$tools/generate_keys" --account $account -p 2>/dev/null | tail -1) || mine=
fi
if [[ "$mine" != "$public" ]]; then
  cat <<EOF
release stopped: the private key for SUPublicEDKey is not here.
  In Info.plist.in: $public
  Found:            ${mine:-none}
Import your backup:  $tools/generate_keys --account $account -f <backup file>
or point to it:      SPARKLE_KEY_FILE=<backup file> tools/release.sh
Never make a new key for this: installed copies accept only the old one.
EOF
  exit 1
fi

# One build number for all packages, so none of them looks newer than another.
export BUILD_NUMBER=$(date -u +%Y%m%d%H%M)
unset ZM_UPDATE_TEST
rm -rf "$dist"
mkdir -p "$dist"

package() { # name, then build.sh arguments
  local name=$1; shift
  SIGN_IDENTITY=- ZM_SLOT=$slot "$repo/build.sh" "$@" | tail -1
  codesign --verify --deep --strict "$built"
  # Nothing personal may ship: no developer name, team, or home-folder path.
  if LC_ALL=C grep -r -a -l -F "$HOME" "$built" >/dev/null; then
    echo "release failed: $name contains a home-folder path"; exit 1
  fi
  if [[ "$(codesign -dvv "$built" 2>&1 | grep -c '^Authority=')" != 0 ]]; then
    echo "release failed: $name is signed with a certificate, not ad hoc"; exit 1
  fi
  [[ "$(plutil -extract CFBundleVersion raw "$built/Contents/Info.plist")" == "$BUILD_NUMBER" ]] \
    || { echo "release failed: $name has another build number"; exit 1; }
  local stage="$dist/stage-$name"
  mkdir -p "$stage"
  ditto "$built" "$stage/ZapretMac.app"
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname "ZapretMac $version" -srcfolder "$stage" -fs APFS -format ULFO \
    "$dist/ZapretMac-$version-$name.dmg"
  (cd "$stage" && ditto -c -k --sequesterRsrc --keepParent ZapretMac.app "$dist/ZapretMac-$version-$name.zip")
  rm -rf "$stage"
  echo "packaged $name"
}

package AppleSilicon --arch arm64
package Intel --arch x86_64
package Universal --universal

# The feed: only the newest version, from the Universal zip, which fits every Mac.
feed="$dist/feed"
mkdir "$feed"
cp "$dist/ZapretMac-$version-Universal.zip" "$feed/"
# What is new, from the changelog's section for this version.
awk -v v="## [$version]" 'index($0, "## [") == 1 { on = index($0, v) == 1; next } on' "$repo/CHANGELOG.md" \
  | sed -E 's/<[^>]+>//g' > "$feed/ZapretMac-$version-Universal.md"
grep -q '[^[:space:]]' "$feed/ZapretMac-$version-Universal.md" || { echo "release failed: CHANGELOG.md has no section for $version"; exit 1; }
"$tools/generate_appcast" $signing --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "https://github.com/gorlev/ZapretMac/releases/download/v$version/" \
  --link "https://github.com/gorlev/ZapretMac/releases/tag/v$version" -o "$dist/appcast.xml" "$feed"
rm -rf "$feed"
"$tools/sign_update" $signing --verify "$dist/appcast.xml" || { echo "release failed: the feed is not signed"; exit 1; }
grep -q 'sparkle:edSignature="' "$dist/appcast.xml" || { echo "release failed: the archive is not signed"; exit 1; }
grep -q "<sparkle:version>$BUILD_NUMBER</sparkle:version>" "$dist/appcast.xml" || { echo "release failed: the feed has another build number"; exit 1; }
(cd "$dist" && shasum -a 256 *.dmg *.zip > SHA256SUMS.txt && cat SHA256SUMS.txt)
echo "wrote $dist. Upload all of it, with appcast.xml, to the release v$version."
