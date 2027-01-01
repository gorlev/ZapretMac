#!/bin/zsh
# Force-quits a running test copy and checks that no proxy is left behind.
# Uses a pretend networksetup and a store in /tmp, so this Mac's own network
# settings are never read or changed. ZM_SLOT=<n> tests that worker's build.
set -u
slot="${ZM_SLOT:-}"
app=~/Applications/ZapretMac.app/Contents/MacOS/ZapretMac
[[ -n "$slot" ]] && app=~/Library/Developer/ZapretMac/slot-$slot/ZapretMac.app/Contents/MacOS/ZapretMac
app="${app:A}"
dir=$(mktemp -d /tmp/ZapretMac-guard.XXXXXX)
port=$(( 19881 + 10 * ${slot:-0} ))
cat > $dir/networksetup <<'SH'
#!/bin/sh
# One service, Wi-Fi: its SOCKS proxy is in the files next to this script.
cd "$(dirname "$0")" || exit 1
case "$1" in
  -listallnetworkservices) echo "An asterisk (*) denotes that a network service is disabled."; echo Wi-Fi ;;
  -getsocksfirewallproxy) printf 'Enabled: %s\nServer: %s\nPort: %s\n' "$(cat on)" "$(cat server)" "$(cat port)" ;;
  -getautoproxyurl) printf 'URL: (null)\nEnabled: No\n' ;;
  -setsocksfirewallproxy) echo "$3" > server; echo "$4" > port; echo Yes > on ;;
  -setsocksfirewallproxystate) [ "$3" = on ] && echo Yes > on || echo No > on ;;
esac
case "$1" in -set*) echo "$*" >> changes ;; esac
exit 0
SH
chmod +x $dir/networksetup
failed=0
check() { if [[ "$2" == "$3" ]]; then echo "PASS $1"; else echo "FAIL $1: $2, not $3"; failed=1; fi }
guards() { pgrep -f "^$app --proxy-guard" | wc -l | tr -d ' '; }
pid=
start() {
  # Sample data turns the bypass on only in an empty store.
  rm -rf $dir/test.store*(N)
  echo Yes > $dir/on; echo ${1:-127.0.0.1} > $dir/server; echo ${2:-$port} > $dir/port; : > $dir/changes
  APP_STORE=$dir/test.store APP_SEED=1 NETWORKSETUP_PATH=$dir/networksetup $app -AppleLanguages "(en)" -ApplePersistenceIgnoreState YES >/dev/null 2>&1 &
  pid=$!
  for i in {1..60}; do [[ $(guards) == 1 ]] && nc -z 127.0.0.1 $port 2>/dev/null && break; sleep 0.25; done
  sleep 1
  check "a guard waits while the bypass is on" "$(guards)" 1
  check "the proxy is on with the bypass" "$(cat $dir/on)" Yes
}
leftover() { for p in $(pgrep -f "^${app:h:h}/Helpers/tpws"); do kill $p; done }
settle() { for i in {1..40}; do [[ $(guards) == 0 ]] && break; sleep 0.25; done }

start
kill -9 $pid; wait $pid 2>/dev/null; settle
check "a force quit turns the proxy off" "$(cat $dir/on)" No
check "the guard ends after its work" "$(guards)" 0
leftover

start
kill -TERM $pid; wait $pid 2>/dev/null; settle
check "an app ended from outside leaves no proxy on" "$(cat $dir/on)" No
leftover

start
for p in $(pgrep -f "^$app --proxy-guard"); do kill $p; done
sleep 0.5
check "the guard stays when it is asked to end" "$(guards)" 1
kill -9 $pid; wait $pid 2>/dev/null; settle
check "and still turns the proxy off" "$(cat $dir/on)" No
leftover

export APP_SYSTEM_PROXY=1
start 10.0.0.1 1080
check "the system proxy option points to tpws" "$(cat $dir/server):$(cat $dir/port)" 127.0.0.1:$port
kill -9 $pid; wait $pid 2>/dev/null; settle
check "a force quit brings the earlier proxy back" "$(cat $dir/server):$(cat $dir/port) $(cat $dir/on)" "10.0.0.1:1080 Yes"
leftover
unset APP_SYSTEM_PROXY

# Snapshot mode quits by itself, the normal way.
export APP_SNAPSHOT=$dir/shots APP_SNAPSHOT_PAGES=overview
start
for i in {1..120}; do kill -0 $pid 2>/dev/null || break; sleep 0.25; done
wait $pid 2>/dev/null; settle
check "a normal quit turns the proxy off" "$(cat $dir/on)" No
check "and leaves no guard" "$(guards)" 0

rm -rf $dir
(( failed )) && { echo "GUARD TEST FAIL"; exit 1; }
echo "GUARD TEST PASS"
