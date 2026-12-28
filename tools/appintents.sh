#!/bin/zsh
# Writes Metadata.appintents, the list of Shortcuts actions macOS reads from an
# app bundle. Xcode makes it for app targets; a Swift package build only leaves
# the compiler's constant values (.swiftconstvalues), so this runs Apple's
# processors on them: the actions first, then the Siri phrases of the ready-made
# shortcuts. Fails when an action in the sources is missing from the result.
# Usage: tools/appintents.sh <objects dir> <app>/Contents <arch>...
#   <objects dir>  .../ZapretMac-p.build/Objects-normal, with one folder per architecture
set -euo pipefail
here=${0:A:h}
repo=${here:h}
module=ZapretMac
objects=$1 contents=$2
shift 2
die() { echo "Shortcuts metadata failed: $1"; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
developer=$(xcode-select -p)
[[ -n "${DEVELOPER_DIR:-}" ]] && developer=$DEVELOPER_DIR
processor=$(xcrun --find appintentsmetadataprocessor 2>/dev/null) || die "appintentsmetadataprocessor not found; it comes with Xcode, not with the Command Line Tools"
xcode=$(xcodebuild -version | sed -n 's/^Build version //p')
target=$(sed -n 's|.*<key>LSMinimumSystemVersion</key><string>\([^<]*\)</string>.*|\1|p' "$repo/Info.plist.in")
[[ -n "$xcode" && -n "$target" ]] || die "no Xcode version or minimum system version"

args=()
for arch in "$@"; do
  dir="$objects/$arch"
  [[ -s "$dir/$module.SwiftFileList" ]] || die "no source list in $dir"
  # A release build has one file for the module, a debug build one per source.
  # Only names of current sources count: files of deleted ones stay behind.
  : > "$work/$arch.values"
  for name in "$module-primary" "$module-master" ${(f)"$(sed 's|.*/||; s|\.swift$||' "$dir/$module.SwiftFileList")"}; do
    [[ -f "$dir/$name.swiftconstvalues" ]] && echo "$dir/$name.swiftconstvalues" >> "$work/$arch.values"
  done
  [[ -s "$work/$arch.values" ]] || die "no .swiftconstvalues in $dir"
  args+=(--target-triple "$arch-apple-macos$target" --source-file-list "$dir/$module.SwiftFileList"
         --swift-const-vals-list "$work/$arch.values")
done

"$processor" --toolchain-dir "$developer/Toolchains/XcodeDefault.xctoolchain" --module-name $module \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" --xcode-version "$xcode" --platform-family macOS \
  --deployment-target "$target" $args --output "$work" --force --compile-time-extraction \
  --deployment-aware-processing --no-app-shortcuts-localization > "$work/log" 2>&1 \
  || { cat "$work/log"; die "$processor:t stopped"; }
grep -E "error:|warning:" "$work/log" && die "see above"

data="$work/Metadata.appintents/extract.actionsdata"
[[ -s "$data" ]] || { cat "$work/log"; die "no actions were written"; }
python3 - "$data" "$repo/Sources/$module" <<'PY' || die "the actions do not match the sources"
import json, pathlib, re, sys
data = json.load(open(sys.argv[1]))
source = "\n".join(p.read_text() for p in pathlib.Path(sys.argv[2]).rglob("*.swift"))
wanted = set(re.findall(r"^[^/\n]*\bstruct (\w+)\s*:[^{\n]*\bAppIntent\b", source, re.M))
found = set(data["actions"])
if not wanted or wanted != found:
    sys.exit(f"in the sources: {sorted(wanted)}\nin the metadata: {sorted(found)}")
if "AppShortcutsProvider" in source and not data.get("autoShortcuts"):
    sys.exit("the ready-made shortcuts are missing")
PY

# Teaches Siri the phrases. They go into <lang>.lproj/nlu.appintents; a language
# without an AppShortcuts.strings gets the English ones.
xcrun appintentsnltrainingprocessor --infoplist-path "$contents/Info.plist" --temp-dir-path "$work/phrases" \
  --bundle-id "$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")" --product-path "$contents/Resources" \
  --extracted-metadata-path "$work/Metadata.appintents" --deployment-postprocessing --archive-ssu-assets \
  > "$work/log" 2>&1 || { cat "$work/log"; die "the phrase processor stopped"; }
[[ -s "$contents/Resources/en.lproj/nlu.appintents/nlu.lzfse" ]] || { cat "$work/log"; die "no phrases were written"; }

rm -rf "$contents/Resources/Metadata.appintents"
cp -R "$work/Metadata.appintents" "$contents/Resources/"
