#!/bin/zsh
# A real in-app update from 1.0.1 to 1.0.2, end to end, and the ones that must
# be refused. Two ad hoc copies in a temp folder, signed for a throwaway key,
# with their own bundle id, defaults, and store; a feed on localhost; Sparkle's
# own windows, whose buttons UpdateTestHook.swift presses. Your app, your data,
# the keychain, and the proxy settings are not touched.
# Usage: ZM_SLOT=<n> tools/update-test.sh [--keep]      needs a login session
set -uo pipefail
here=${0:A:h}
repo=${here:h}
slot="${ZM_SLOT:?set ZM_SLOT, see build.sh}"
work=/private/tmp/ZapretMac-update-$slot
id=com.gorlev.zapretmac.updatetest
port=$(( 20900 + slot ))
rm -rf "$work"; mkdir -p "$work/www" "$work/apps" "$work/keys"
failures=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; failures=$((failures + 1)); fi; }

server=
stop_apps() { pkill -f "^(/private)?/tmp/ZapretMac-update-$slot/apps/" 2>/dev/null; sleep 1; }
clean() {
  stop_apps
  [[ -n "$server" ]] && kill $server 2>/dev/null
  rm -rf "$work/keys" "$HOME/Library/Caches/$id"
  defaults delete $id >/dev/null 2>&1
  defaults delete com.gorlev.zapretmac.test.slot77 >/dev/null 2>&1
  local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  for app in "$work"/apps/*/ZapretMac.app(N) "$work"/new/ZapretMac.app(N); do $lsregister -u "$app" 2>/dev/null; done
  [[ "$keep" == 1 ]] || rm -rf "$work"
}
keep=0; [[ " $* " == *" --keep "* ]] && keep=1
trap clean EXIT

SIGN_IDENTITY=- ZM_UPDATE_TEST=1 ZM_SLOT=$slot-update "$repo/build.sh" || exit 1
built="$HOME/Library/Developer/ZapretMac/slot-$slot-update/ZapretMac.app"
tools="$HOME/Library/Developer/ZapretMac/build-$slot-update-updatetest/artifacts/sparkle/Sparkle/bin"
public=$(swift "$here/update_key.swift" create "$work/keys/right") || exit 1
swift "$here/update_key.swift" create "$work/keys/wrong" >/dev/null || exit 1

make_copy() { # folder, version, build number, name of this run, signing identity
  local app="$1/ZapretMac.app" plist="$1/ZapretMac.app/Contents/Info.plist"
  mkdir -p "$1"; ditto "$built" "$app"
  plutil -replace CFBundleIdentifier -string $id "$plist"
  plutil -replace CFBundleShortVersionString -string $2 "$plist"
  plutil -replace CFBundleVersion -string $3 "$plist"
  plutil -replace SUPublicEDKey -string "$public" "$plist"
  plutil -replace SUFeedURL -string "http://localhost:$port/$4.xml" "$plist"
  plutil -replace ZMTestStore -string "/tmp/ZapretMac-update-$slot/$4.store" "$plist"
  plutil -replace ZMTestLog -string "$work/$4.log" "$plist"
  plutil -replace ZMTestBypass -string "${6:-off}" "$plist"
  codesign --force --sign "${5:--}" "$app" 2>/dev/null
  : > "$work/$4.log"
}

make_feed() { # name of this run: its archive and signed feed
  make_copy "$work/new" 1.0.2 202701010002 $1 - off
  mkdir -p "$work/feed"
  (cd "$work/new" && ditto -c -k --sequesterRsrc --keepParent ZapretMac.app "$work/feed/$1.zip")
  printf '### Fixed\n\n- A test of the update window.\n' > "$work/feed/$1.md"
  "$tools/generate_appcast" --ed-key-file "$work/keys/right" --embed-release-notes --maximum-deltas 0 \
    --download-url-prefix "http://localhost:$port/" -o "$work/www/$1.xml" "$work/feed" >/dev/null || exit 1
  mv "$work/feed/$1.zip" "$work/www/"; rm -rf "$work/feed" "$work/new"
}

# As a browser leaves a download that the person then approved in Privacy &
# Security (the 0x40 bit). An unapproved one never gets to run at all.
quarantine() { xattr -r -w com.apple.quarantine "01c3;$(printf %x $(date +%s));Safari;$(uuidgen)" "$1"; }
version() { plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist"; }
wait_for() { for _ in {1..$3}; do grep -q -- "$2" "$1" && return 0; sleep 1; done; return 1; }
run() { # name of this run
  open -n "$work/apps/$1/ZapretMac.app"
}

(cd "$work/www" && exec python3 -m http.server $port --bind localhost) >"$work/server.log" 2>&1 &
server=$!

echo "== an update, with the bypass on"
make_feed good
make_copy "$work/apps/good" 1.0.1 202701010001 good - on
app="$work/apps/good/ZapretMac.app"
quarantine "$app"
check "the old copy is quarantined" 'xattr -p com.apple.quarantine "$app" >/dev/null 2>&1'
run good
wait_for "$work/good.log" '^\[1.0.2\] launched' 120
sleep 2
cat "$work/good.log"
check "the new version is in place" '[[ $(version "$app") == 1.0.2 ]]'
check "it started by itself" 'grep -q "^\[1.0.2\] launched" "$work/good.log" && pgrep -f "^$app/Contents/MacOS/ZapretMac" >/dev/null'
check "it is a menu bar app again (accessory)" 'grep -q "^\[1.0.2\] launched.*policy=1" "$work/good.log"'
check "the old one quit the ordinary way" 'grep -q "^\[1.0.1\] quitting" "$work/good.log"'
old_pid=$(sed -n 's/^\[1.0.1\] bypass=running pid=//p' "$work/good.log")
check "its tpws is gone (pid ${old_pid:-none})" '[[ -n "$old_pid" ]] && ! kill -0 $old_pid 2>/dev/null'
check "the bypass is on again" 'grep -q "^\[1.0.2\] launched bypass=running" "$work/good.log"'
check "nothing in the new copy is quarantined" '! xattr -r "$app" | grep -q com.apple.quarantine'
check "its signature is intact" 'codesign --verify --deep --strict "$app" 2>/dev/null'
check "only the feed and one archive were fetched" '[[ $(grep -c "\"GET" "$work/server.log") == 2 ]]'
stop_apps

echo "== an update, with the bypass off"
make_feed off
make_copy "$work/apps/off" 1.0.1 202701010001 off
quarantine "$work/apps/off/ZapretMac.app"
run off
wait_for "$work/off.log" '^\[1.0.2\] launched' 120
check "the bypass stays off" 'grep -q "^\[1.0.2\] launched bypass=stopped" "$work/off.log"'
stop_apps

refused() { # name, what
  local run_name=$1
  make_copy "$work/apps/$1" 1.0.1 202701010001 $1
  run $1
  wait_for "$work/$1.log" "] error" 60
  sleep 3
  grep -E "error|click" "$work/$1.log" | cut -c1-240
  check "$2 is refused" 'grep -q "\] error" "$work/$run_name.log" && ! grep -q "^\[1.0.2\]" "$work/$run_name.log" && [[ $(version "$work/apps/$run_name/ZapretMac.app") == 1.0.1 ]]'
  stop_apps
}

echo "== updates that must be refused"
make_feed tampered
printf 'X' | dd of="$work/www/tampered.zip" bs=1 seek=100000 conv=notrunc 2>/dev/null
refused tampered "a tampered archive"

make_feed wrongkey
right_sig=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$work/www/wrongkey.xml" | head -1)
wrong_sig=$("$tools/sign_update" --ed-key-file "$work/keys/wrong" -p "$work/www/wrongkey.zip")
python3 -c 'import sys; p, a, b = sys.argv[1:]; s = open(p).read(); assert a and a in s; open(p, "w").write(s.replace(a, b))' \
  "$work/www/wrongkey.xml" "$right_sig" "$wrong_sig" || exit 1
"$tools/sign_update" --ed-key-file "$work/keys/right" "$work/www/wrongkey.xml" >/dev/null
refused wrongkey "an archive signed with another key"

make_feed wrongfeed
"$tools/sign_update" --ed-key-file "$work/keys/wrong" "$work/www/wrongfeed.xml" >/dev/null
refused wrongfeed "a feed signed with another key"

make_feed edited
sed -i '' 's/A test of the update window/An edited feed/' "$work/www/edited.xml"
refused edited "an edited feed"

echo "== a copy signed with a certificate"
identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"')
if [[ -n "$identity" ]]; then
  make_feed dev
  make_copy "$work/apps/dev" 1.0.1 202701010001 dev "$identity"
  run dev
  wait_for "$work/dev.log" "no in-app install" 60
  cat "$work/dev.log"
  check "it links to the release page" 'grep -q "signedWithCertificate" "$work/dev.log" && ! grep -q "start=" "$work/dev.log"'
  check "it never asked for the feed" '! grep -q "dev.xml" "$work/server.log"'
else
  echo "SKIP no Apple Development certificate on this Mac"
fi

(( failures )) && { echo "UPDATE TEST FAIL ($failures)"; exit 1; }
echo "UPDATE TEST PASS"
