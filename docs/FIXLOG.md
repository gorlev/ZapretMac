# Fix log

## No site opened after quitting on a Mac that wants a password for network settings
Symptom: where macOS refuses `networksetup` without an administrator, quitting, a crash, or Cancel in the password prompt left the system proxy on with nothing listening.
Cause: quitting and the guard process never asked for a password, and turning off stopped tpws before the proxy was back.
Fix: `turnOff` puts the proxy back first and stops tpws only after that. `QuitFlow` asks at quit, and the guard opens the app again once after a crash.
Rule: stop tpws last. A change of the proxy can be refused, so every way out needs an answer for that. `tools/guard-test.sh` covers crash and quit with a refusal.

## The reason for Transparent mode being off disappeared
Symptom: after an update Transparent mode was off, without a word.
Cause: `checkHelper` set the notice and the bypass that resumed right after it cleared it.
Fix: the wish for the mode is saved (`Prefs.transparentReturn`), the notice is computed from it, and the mode comes back with the helper.

## "Address already in use" when the bypass was turned on
Symptom: turning the bypass on failed now and then, and worked when tried again a little later.
Cause: macOS refuses a port while a socket of another user is left on it, even a closed connection in its 30-second wait. After Transparent mode those belong to root, and the local tpws runs as the user.
Fix: tpws sets `SO_REUSESHAREUID`, and the engine waits for a held port (`TPWSPortWait`). The system proxy goes on only once tpws listens.
Rule: the change from root to user cannot be tested without root. Check in the real trial: Transparent mode on, open sites, switch to the system proxy.

## No site opened after ZapretMac was force-quit
Symptom: the system proxy stayed on after a crash or force quit, and the internet was gone until the next launch.
Cause: a killed app runs no code, so nothing put the settings back.
Fix: while the bypass runs, a second process waits on a pipe from the app. When the pipe closes without a word, it puts the settings back (`ProxyGuard`).
Rule: test it with `tools/guard-test.sh`, which kills a real copy of the app on a pretend `networksetup`.

## The bypass showed as on after it was turned off
Symptom: turned off within a moment of turning it on, the app said running, tpws was gone, and the system proxy stayed set.
Cause: the engine asked whether the port was ready, was stopped while it waited, and then marked itself running (`Engine.start`).
Fix: it looks at the generation and the state again after the wait.
Rule: after every `await`, check again that the thing you waited for is still wanted.

## No site opened after the bypass was turned off
Symptom: with the system proxy, the internet was gone until ZapretMac ran again.
Cause: the SOCKS proxy was entered by hand in System Settings > Network. The app undid only what it had set, so apps kept connecting to 127.0.0.1:1088, where nothing listened ("Connection refused" in the system log). A service renamed while on was left the same way: restoring by its old name failed and stopped there.
Fix: when the bypass stops, at quit, and at launch, every service that still points to tpws's port is turned off (`pauseManual`), and comes back with the bypass (`resumeManual`).
Rule: look at the Mac's real settings, not only at what the app remembers. To see who changed a proxy, read `authd` and `configd` in the system log.

## Some connections hang in Transparent mode (open)
Symptom: pages sometimes stall. 14 of 400 connections to port 443 never connected, while port 853 on the same address and tpws's own port had none.
Seen: the hanging sockets have no local port yet, so they wait in a network extension before pf and tpws. With ZapretMac off, port 443 had none and port 80 had 2 of 400. Kaspersky's system extension was loaded, with its protection paused.
Not proven: that Kaspersky causes it. Measure again on a Mac without it.
Rule: measure tpws with Transparent mode off. With it on, the traffic goes through two copies, and connect times and failures mislead.

## Sites added in Transparent mode worked but never showed up in the app
Symptom: a blocked site opened after three tries, the automatic list stayed empty, and a restart forgot the site.
Cause: with --user=root, tpws gives its automatic list file to root as it starts. The helper had made the app's user the owner before that.
Fix: the helper changes the owner once tpws listens (`shareAutoList`).
Rule: the fake helper runs tpws as the user, so it cannot show file owner problems. Check owner and mode in the real trial.

## Blocked sites were never added automatically with the system proxy
Symptom: the option was on, a blocked site was reloaded many times, and the automatic list stayed empty.
Cause: with My list the PAC file sends unlisted sites directly. tpws adds a site only after it sees it fail, and it never saw one.
Fix: with the option on, the system proxy is the SOCKS proxy (`proxyMode`); tpws leaves unlisted sites unchanged.
Rule: two options that work alone need a check together. To see tpws learn a site, resolve a name to 192.0.2.1 while Transparent mode is on.

## A blocked site opened in Transparent mode until My list got its first site
Symptom: discord.com, added automatically, opened in Transparent mode and later stopped, with the same strategy.
Cause: Transparent mode ignored the automatic list. An empty hostlist file means every site to tpws, which hid it; one site in My list ended that.
Fix: in Transparent mode the hostlist file also gets the automatic sites (`hostlistSites`).
Rule: test each mode with a site that is only in the automatic list, and with My list both empty and not.

## The helper crashed when macOS stopped it
Symptom: a crash report for ZapretMacHelper after each helper update and removal; its cleanup on stop never ran.
Cause: a closure in main.swift belongs to the main actor, but the signal source ran it on a global queue. Swift stops the process then. The remove script flushed the rules itself, so nothing was left behind.
Fix: the handler is `@Sendable`, in `onTerminate`. `--check-stop` runs it without root, and the self-test calls that.
Rule: look for crash reports after a real trial, even when the result looks clean.

## Transparent mode was on, but no web traffic reached tpws
Symptom: the helper ran, the pf rules were active (QUIC was refused), and blocked sites stayed blocked.
Cause: Kaspersky's network extension opens every web connection again as root, and the rules leave root alone. It does the same with tpws's own connections, so rules that include root would loop forever.
Fix: `TransparentCheck` connects to an address no server has; only the redirect can answer. Two misses show a warning and offer the system proxy.
Rule: loaded rules are not proof. Measure that a connection arrives, several times and with a known answer, before calling a mode on.

## A code hash alone did not identify the app
Symptom: in a prototype, a library injected with DYLD_INSERT_LIBRARIES talked to a helper that trusts the app's code hash.
Cause: the ad hoc app had no hardened runtime, so other code could run inside a process with the right hash.
Fix: `tools/sign-app.sh` signs ad hoc copies with the hardened runtime and a library constraint that allows only the bundled Sparkle.
Rule: before trusting a process by its signature, make sure no other code can get into it, and test that with an injected library.

## Snapshots used the person's own accent color
Symptom: snapshot runs came out blue after the accent was set to Blue in the real app.
Cause: ThemeStore read and wrote `appearance.accent` in UserDefaults.standard even when APP_STORE pointed at a test store.
Fix: test, seed, and snapshot runs ignore the saved accent and never write it.
Rule: every preference read in a test run comes from a test suite or a default, never the person's real defaults.

## The first site check after turning on could fail
Symptom: a site opened through tpws right after the switch turned on failed with CFNetwork error 310, now and then.
Cause: the engine marked tpws running 600 ms after launch or on its "Running as" line, before the port took connections.
Fix: the engine marks it running only once 127.0.0.1:<port> accepts a connection.
Rule: "ready" means the thing answers, never that time passed or a log line appeared.

## Self-tests hung with no output
Symptom: every self-test run sat idle and printed nothing; the app's main thread waited for events.
Cause: the self-test started from ContentView.task, which never runs when macOS opens no window (a locked screen does that).
Fix: AppDelegate starts the self-test at launch; it needs no window. Snapshots still need an unlocked screen.
Rule: test hooks that need no UI start from app launch, never from a view.

## A force-quit left tpws holding the port
Symptom: after ZapretMac was killed, the next start failed with "bind: Address already in use".
Cause: tpws is a child process and keeps running when the app is killed.
Fix: tpws writes a pid file; before starting, the engine stops a leftover process that is our tpws binary.
Rule: every helper process the app starts can be found and stopped by the next launch.

## Transparent mode would have turned itself off at once (caught before shipping)
Symptom: in review, the one-shot XPC call that started tpws closed its connection right after the reply.
Cause: the helper treats a dropped connection as the app being gone and cleans up (S-082), so it would undo the start immediately.
Fix: the connection that starts tpws stays open until stop; on a restart the old one closes only after the new start succeeded.
Rule: when a peer cleans up on disconnect, the connection's lifetime is the feature's lifetime.

## Transparent mode verified on the real Mac (2026-11-25)
Not a bug: the first end-to-end run. With the helper approved, turning the mode on ran tpws as root (`--user=root --port=1088`), released the system proxy, and a `curl --noproxy '*' https://example.com` was redirected by pf to 127.0.0.1:1088 (netstat showed the Mac's LAN address connected to tpws's port) and got 200. Turning it off stopped the root tpws, brought back the user's SOCKS tpws and PAC proxy, and no further connections were redirected.
Note: the running helper predates S-105, so it still had no IPv6 bind; macOS restarts it with the new binary after the app is reinstalled and the helper re-registered or the Mac restarts.
Rule: a feature that changes the system is done only after one real run on a real Mac, with the before-state recorded and restored.

## Transparent mode could not start in 1.0.0
Symptom: turning Transparent mode on failed; pfctl refused the helper's rules.
Cause: the rules had filter lines before the redirects. pf wants translation rules (`rdr`) ahead of filter rules (`pass`, `block`) and rejects the whole file otherwise.
Fix: `TransparentMode` writes every `rdr` line first. `pfctl -nf` accepts the new rules; a run with the real helper is still to be done.
Rule: after changing the pf rules, parse them with `pfctl -nf` before shipping; a test that only compares text does not catch the order.
