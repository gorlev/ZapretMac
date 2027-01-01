#!/bin/zsh
# Builds ZapretMac and installs it to ~/Applications/ZapretMac.app.
# Build products live in ~/Library/Developer/ZapretMac, outside the repo
# (and outside Dropbox or iCloud, which would try to sync them).
#
# Usage: ./build.sh            release build, install (no debug symbols or local paths)
#        ./build.sh --debug    debug build, install
#        ./build.sh --open     install, then quit the running copy and open the new one
#        ./build.sh --universal  Apple silicon and Intel in one app (for downloads)
#        ./build.sh --arch arm64 | --arch x86_64   one architecture only (smaller downloads)
set -euo pipefail
here=${0:A:h}
name="ZapretMac"
# ZM_SLOT=<n> gives a parallel worker its own build folder and app copy
# (~/Library/Developer/ZapretMac/slot-<n>/ZapretMac.app) instead of ~/Applications.
slot="${ZM_SLOT:-}"
scratch="$HOME/Library/Developer/$name/build${slot:+-$slot}"
config=release
[[ " $* " == *" --debug "* ]] && config=debug
# Architectures for a download build; empty builds for this Mac only.
archs=()
[[ " $* " == *" --universal "* ]] && archs=(arm64 x86_64)
args=("$@")
for (( i = 1; i <= ${#args}; i++ )); do
  [[ "${args[i]}" == --arch ]] && archs=("${args[i+1]}")
done
# tools/update-test.sh: the app with the hook that clicks through an update.
[[ "${ZM_UPDATE_TEST:-}" == 1 ]] && { [[ -n "$slot" ]] || { echo "an update test build needs ZM_SLOT"; exit 1; }; scratch="$scratch-updatetest"; }
for a in $archs; do [[ $a == arm64 || $a == x86_64 ]] || { echo "unknown architecture: $a (use arm64 or x86_64)"; exit 1; }; done
(( ${#archs} )) && scratch="$scratch-${(j:-:)archs}"

# Sign with your Apple Development certificate when you have one (Xcode >
# Settings > Accounts). Otherwise sign ad hoc, which is fine for your own Mac.
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"' || true)
fi
[[ -n "$identity" ]] || identity=-

if (( ${#archs} )); then
  # The x86_64 note is Apple's reminder that Intel support is ending; the build is fine.
  archflags=(); for a in $archs; do archflags+=(--arch $a); done
  swift build -c $config $archflags --package-path "$here" --scratch-path "$scratch" 2>&1 \
    | grep -E "error|warning|Build complete" | grep -v "^\[" | grep -v "x86_64 architecture is deprecated" || true
  products="$scratch/out/Products/${(C)config}"
else
  swift build -c $config --package-path "$here" --scratch-path "$scratch" 2>&1 | grep -E "error|warning|Build complete" | grep -v "^\[" || true
  products="$scratch/$config"
fi
bin="$products/$name"
helper="$products/${name}Helper"
[[ -x "$bin" && -x "$helper" ]] || { echo "build failed"; exit 1; }
# swift build can report success while an edited file failed to compile. Catch that.
# Each program against its own sources: a change in the helper does not touch the app's binary.
stale=$({ find "$here/Sources" -name '*.swift' -newer "$bin" -not -path "*/${name}Helper/*"
  find "$here/Sources/${name}Helper" "$here/Sources/${name}Kit" -name '*.swift' -newer "$helper"; } | head -1)
if [[ -n "$stale" ]]; then
  echo "build failed: binary is older than $stale"
  swift build -c $config --package-path "$here" --scratch-path "$scratch" 2>&1 | grep -E "error" | head -20
  exit 1
fi

# tpws, zapret's bypass engine, built from Vendor/zapret/tpws as a universal
# binary. Rebuilt only when its sources change.
tpws_dir="$HOME/Library/Developer/$name/tpws"
if [[ ! -x "$tpws_dir/tpws" || -n "$(find "$here/Vendor/zapret/tpws" -newer "$tpws_dir/tpws" -type f | head -1)" ]]; then
  echo "building tpws"
  mkdir -p "$tpws_dir"
  rsync -a --delete --exclude tpws "$here/Vendor/zapret/tpws/" "$tpws_dir/"
  rm -f "$tpws_dir/tpws"
  make -s -C "$tpws_dir" mac >/dev/null 2>"$tpws_dir/build.log" || { cat "$tpws_dir/build.log"; echo "tpws build failed"; exit 1; }
fi

app="$HOME/Applications/$name.app"
[[ -n "$slot" ]] && app="$HOME/Library/Developer/$name/slot-$slot/$name.app"
mkdir -p "${app:h}"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers" "$app/Contents/Library/LaunchDaemons" "$app/Contents/Frameworks"
cp "$bin" "$app/Contents/MacOS/$name"
# The root helper for Transparent mode (S-080). SMAppService registers it from
# this LaunchDaemon plist once the person approves it in Login Items.
cp "$helper" "$app/Contents/MacOS/${name}Helper"
cp "$here/LaunchDaemon.plist" "$app/Contents/Library/LaunchDaemons/com.gorlev.zapretmac.helper.plist"
cp "$tpws_dir/tpws" "$app/Contents/Helpers/tpws"
# tpws is universal; a one-architecture build keeps only its slice.
(( ${#archs} == 1 )) && lipo -thin "$archs[1]" "$tpws_dir/tpws" -output "$app/Contents/Helpers/tpws"
# Sparkle installs updates. Its XPC services are for sandboxed apps only, and
# its headers are for compilers.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
ditto "$scratch/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$sparkle"
for part in XPCServices Headers PrivateHeaders Modules; do rm -rf "$sparkle/$part" "$sparkle/Versions/B/$part"; done
sparkle_code=("$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle")
if (( ${#archs} == 1 )); then
  for binary in Autoupdate Updater.app/Contents/MacOS/Updater Sparkle; do
    lipo "$sparkle/Versions/B/$binary" -thin "$archs[1]" -output "$sparkle/Versions/B/$binary"
  done
fi
# The licenses of what ships inside the app; Settings > About opens them.
{ echo "ZapretMac contains zapret's tpws and Sparkle."; echo
  echo "==== zapret, https://github.com/bol-van/zapret"; echo; cat "$here/Vendor/zapret/LICENSE.txt"; echo
  echo "==== Sparkle, https://sparkle-project.org"; echo; cat "$scratch/artifacts/sparkle/Sparkle/LICENSE"
} > "$app/Contents/Resources/Acknowledgements.txt"
# Release builds drop debug symbols: they hold the absolute paths of the
# source and build folders (your home folder, so your user name).
if [[ $config == release ]]; then
  strip -S -x "$app/Contents/MacOS/$name" "$app/Contents/MacOS/${name}Helper" "$app/Contents/Helpers/tpws" 2>&1 | grep -v "invalidate the code signature" || true
fi
commit=$(cat "$here/Vendor/zapret/COMMIT" 2>/dev/null || echo unknown)
# The build number only ever rises: UTC has no daylight saving time. A release
# gives all its packages the same one (BUILD_NUMBER, tools/release.sh).
build="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
sed -e "s/__BUILD__/$build/" -e "s/__ZAPRET_COMMIT__/$commit/" "$here/Info.plist.in" > "$app/Contents/Info.plist"
# The icon: Icon/AppIcon.icon -> Resources/Assets.car + AppIcon.icns, rebuilt when it changed.
if [[ -d "$here/Icon/AppIcon.icon" ]]; then
  car="$here/Resources/Assets.car"
  if [[ ! -f "$car" || -n "$(find "$here/Icon" -newer "$car" | head -1)" ]]; then
    "$here/tools/make_icon.sh"
  fi
  cp -X "$car" "$here/Resources/AppIcon.icns" "$app/Contents/Resources/"
fi
# Translations: Localization/<lang>.json -> Resources/<lang>.lproj (checked first).
python3 "$here/tools/l10n.py" build "$app/Contents/Resources" || { echo "localization check failed"; exit 1; }
# The Shortcuts actions: macOS finds them in Resources/Metadata.appintents.
objects="$scratch/out/Intermediates.noindex/$name.build/${(C)config}/$name-p.build/Objects-normal"
"$here/tools/appintents.sh" "$objects" "$app/Contents" ${archs:-$(uname -m)} || { echo "build failed"; exit 1; }
# Nothing that leaves this Mac may name it: no home-folder path in a release build.
if [[ $config == release ]] && grep -r -l -a -F "$HOME" "$app" >/dev/null 2>&1; then
  echo "build failed: the app contains your home folder path:"
  grep -r -l -a -F "$HOME" "$app"
  exit 1
fi
xattr -cr "$app"
codesign --force --options runtime --sign "$identity" "$app/Contents/Helpers/tpws" 2>&1 | grep -v "replacing existing signature" || true
codesign --force --options runtime --identifier com.gorlev.zapretmac.helper --sign "$identity" "$app/Contents/MacOS/${name}Helper" 2>&1 | grep -v "replacing existing signature" || true
# Inside out: Sparkle's tools, the framework, then the app (tools/sign-app.sh).
for code in $sparkle_code; do
  codesign --force --options runtime --sign "$identity" "$code" 2>&1 | grep -v "replacing existing signature" || true
done
"$here/tools/sign-app.sh" "$app" "$identity" || { echo "build failed: signing"; exit 1; }
echo "installed $app (signed: ${identity})"

if [[ " $* " == *" --open "* ]]; then
  osascript -e "quit app \"$name\"" 2>/dev/null || true
  sleep 0.5
  open "$app"
fi
