<div align="center">

<img src="docs/images/icon.png" width="112" height="112" alt="ZapretMac icon">

# ZapretMac

**Open the sites your network blocks, with one switch.**<br>
A native Mac app for [zapret](https://github.com/bol-van/zapret)'s DPI bypass. No server, no account.

[![Latest release](https://img.shields.io/github/v/release/gorlev/ZapretMac?color=0B7285&label=release)](https://github.com/gorlev/ZapretMac/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/gorlev/ZapretMac/total?color=0B7285)](https://github.com/gorlev/ZapretMac/releases)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](#install)
[![License: MIT](https://img.shields.io/badge/License-MIT-0B7285)](LICENSE)

[Website](https://gorlev.github.io/zapret-apple/) · [Türkçe](https://gorlev.github.io/zapret-apple/tr/) · [Install](#install) · [Getting started](#getting-started) · [No internet?](#no-internet) · [Uninstall](#uninstall) · [Privacy](#privacy-and-safety) · [Limitations](#limitations) · [Changelog](CHANGELOG.md) · [Zapret for iOS](https://github.com/gorlev/Zapret-iOS)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.webp">
  <img src="docs/images/hero-light.webp" alt="ZapretMac on a MacBook: the strategy cards, and the menu bar panel with the bypass on" width="820">
</picture>

</div>

## What it does

Some networks block websites with deep packet inspection (DPI): a filter reads the site's name in the first packets of a connection and cuts it off. zapret's `tpws` reshapes those packets so the filter finds no name, while the website sees a normal connection.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/how-dark.svg">
  <img src="docs/images/how-light.svg" alt="Without ZapretMac, the filter reads the site's name and cuts the connection. With ZapretMac, the name passes the filter in two pieces and the site gets all of it." width="720">
</picture>
</div>

ZapretMac has `tpws` inside. It runs it on your Mac, sends your apps through it, and puts your network settings back when it stops. There is no terminal and no config file, and traffic leaves through your own network.

## Features

- **One switch** in the window and the menu bar, with a global shortcut, and through Siri, Spotlight, and Shortcuts.
- **Ten built-in strategies** in plain words, or your own, built from `tpws` options in a form that checks them.
- **Find a Strategy** says what kind of block you have, tests strategies on your sites, and ranks what works.
- **All sites or your own list**, with domains, IP ranges, subscriptions to community lists, and exceptions that are never touched.
- **Three ways in:** the system proxy, a SOCKS5 address for one browser, or [Transparent mode](#how-it-works) for every app.
- **Fits your networks:** a Wi-Fi network can have its own strategy, or the bypass on or off.
- **Strategy watch** notices when your strategy stops opening your sites and suggests one that works.
- **At home on the Mac:** light and dark, full keyboard control, VoiceOver, and [eight languages](#languages).

<details>
<summary><b>All features</b></summary>

**Turn it on**
- **One switch** in the window, in the menu bar panel, or from any app with a global shortcut. A small on-screen badge confirms the change.
- **Three ways to route traffic:**
  - **SOCKS5 proxy** on `127.0.0.1`, without administrator rights. Point a browser at it.
  - **System proxy:** every app that follows the macOS proxy setting goes through it. With *My list*, a local PAC file sends only the listed sites through `tpws`. With *Add blocked sites automatically* on, every site goes through `tpws`, which changes only the listed ones and adds a site when it turns out to be blocked. The previous proxy setting comes back when ZapretMac stops, quits, or crashes.
  - **Transparent mode:** every app's web traffic goes through `tpws` with no proxy settings at all, over IPv4 and IPv6. It uses a small privileged helper and macOS's own packet filter (see [How it works](#how-it-works)).
- **Share with your network:** phones and other devices on the same Wi-Fi can use the bypass through a SOCKS5 address, with a QR code to scan.

**Choose a strategy**
- **Ten built-in strategies** taken from zapret, each explained in plain words, from a simple split to TLS records, disorder, out-of-band bytes, and HTTP header tricks.
- **Your own strategies** built from `tpws` options in a form: split positions, TLS records, disorder, OOB, ports, protocols, and where changes start and stop. ZapretMac checks the command with `tpws --dry-run` before you save it.
- **Find a Strategy** opens one or more blocked sites with every strategy and ranks what works, fastest first.
  - The *Thorough* scan runs the same `tpws` matrix as zapret's `blockcheck.sh`, testing TLS 1.3 and TLS 1.2 separately and repeating each try if you ask.
  - Before testing, it says what kind of block it found: a DNS block, an IP block, or a filter on the site name.

**Pick the sites**
- **All sites or My list.** *Never Touch* keeps banks, or sites a strategy breaks, out of the bypass.
- **Domains and IP ranges** side by side. Paste many at once, import text files, and undo any change.
- **Subscriptions** to zapret-style host lists and IP lists by URL (gzip too), refreshed daily. Well-known community lists are one click away.
- **Add blocked sites automatically:** when a site does not answer within a fraction of a second, `tpws` also tries it with the strategy. If that works, the page opens and the site goes into its own list. Plain `http://` sites are added after three failed connections within a minute. You can review the list, move entries, or clear it.

**See what happens**
- **Strategy watch** notices when your strategy stops opening your sites, and suggests one that works.
- **Settings per network:** a Wi-Fi network can have its own strategy, or the bypass on or off. ZapretMac switches when you join and leave it.
- **Check a site** opens an address directly and through `tpws`, so you can see whether the strategy helps. `http://` addresses work too, and ZapretMac says so when one leads to another site, as block pages do.
- **Live log** of `tpws` output, filterable by site or errors, with the exact command to copy.
- **Statistics:** how long the bypass has been running, connections, and sites seen.
- **Problem report:** **Help → Problem Report…** makes a text with your settings, the last check and scan, and the end of the log, to copy or save. Site names, IP addresses, Wi-Fi names, and your name are taken out first, and nothing is sent by itself.

**A real Mac app**
- SwiftUI on macOS 26, with standard controls, a menu bar item, and full keyboard control: every action has a menu item and a shortcut.
- Light and dark mode, and an accent color you choose.
- VoiceOver labels, and announcements when the bypass turns on, turns off, or fails, and when a site check or a scan ends.
- A welcome screen that shows how it works, then sets it up in three steps.
- **Updates inside the app:** a downloaded copy shows what is new and installs it after your click. A copy you build links to the release page.
- Opens quietly in the menu bar. The Dock icon shows only while a window is open, and closing the window keeps the bypass running (or quits, if you prefer: **Settings → General**).
- Open at login, and start the bypass when the app opens.
- Actions for Shortcuts, Spotlight, and Siri: turn the bypass on or off, read its status, and choose a strategy.
- **Backup:** export your settings, strategies, sites, and subscriptions to one file, and import them on another Mac.
- No account, no server, no telemetry.

</details>

<table>
  <tr>
    <td width="50%"><picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/finder-dark.webp">
      <img src="docs/images/finder-light.webp" alt="Find a Strategy: a DNS block warning and a ranked list of working strategies with TLS 1.3 and TLS 1.2 results">
    </picture></td>
    <td width="50%"><picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/sites-dark.webp">
      <img src="docs/images/sites-light.webp" alt="Sites: subscriptions, automatically added sites, and a personal list">
    </picture></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Find a Strategy</b></sub></td>
    <td align="center"><sub><b>Sites</b></sub></td>
  </tr>
</table>

## Install

You need **macOS 26** (Tahoe) or later, on Apple silicon or Intel. There are two ways to get ZapretMac:

| | [Download](#option-1-download-the-app) | [Build from source](#option-2-build-from-source) |
|---|---|---|
| What you do | Drag the app to Applications | Run one command, with Xcode installed |
| First launch | Needs one approval in System Settings | Opens normally |
| **Transparent mode** | Yes; asks for an administrator password once, and again after each update | Yes; approve it once in System Settings (needs a free Apple Development certificate) |
| Everything else | Yes | Yes |

**Why the difference?** The download is signed *ad hoc*, without an Apple developer certificate, so macOS asks you to approve it once. Transparent mode uses a helper that runs as root, and for safety it must know which app it may listen to. In a copy you build, that is an app signed with your certificate. A download has no certificate, so its helper trusts exactly the version that installed it, and has to be installed again after an update.

### Option 1: Download the app

1. Download the disk image for your Mac from the [latest release](https://github.com/gorlev/ZapretMac/releases/latest). To see which Mac you have, open the Apple menu → **About This Mac**.
   - **Chip: Apple M1 or later:** `ZapretMac-…-AppleSilicon.dmg`
   - **Processor: Intel:** `ZapretMac-…-Intel.dmg`
   - **Not sure:** `ZapretMac-…-Universal.dmg`, a larger app that runs on both
2. Open it and drag **ZapretMac** onto the **Applications** folder.
3. Open ZapretMac from Applications. macOS says it cannot verify the developer: click **Done**, open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to ZapretMac.

   Or run this once in Terminal instead:

   ```bash
   xattr -dr com.apple.quarantine /Applications/ZapretMac.app
   ```

<a name="option-2-build-from-source-all-features"></a>

### Option 2: Build from source

You need **Xcode 27** or later. For Transparent mode you also need an **Apple Development certificate**, which is free: in Xcode, open **Settings → Accounts**, add your Apple ID, then **Manage Certificates → + → Apple Development**.

```bash
git clone https://github.com/gorlev/ZapretMac.git
cd ZapretMac
./build.sh --open
```

This installs `~/Applications/ZapretMac.app` and opens it. Run it again after a `git pull` to update.

**Used the download before?** First click **Remove Helper** in its **Settings → Advanced**, if you installed the helper, and delete the app from `/Applications`. A copy you build has its own helper and cannot remove that one. Your settings and lists stay.

<details>
<summary><b>What build.sh does</b></summary>

`build.sh`:

1. builds `tpws` from `Vendor/zapret/tpws` as a universal binary (`make mac`),
2. builds the app and the Transparent-mode helper,
3. compiles the icon and the translations,
4. signs everything with your Apple Development certificate (ad hoc if you have none),
5. and installs `~/Applications/ZapretMac.app`.

`--open` restarts the app with the new build. Build products stay in `~/Library/Developer/ZapretMac`, outside the repository. Release builds carry no debug symbols or local folder paths; `SIGN_IDENTITY=- ./build.sh` builds an ad hoc copy like the downloadable one (add `--arch arm64`, `--arch x86_64`, or `--universal`), and `tools/release.sh` builds all three release disk images.

</details>

## Getting started

1. **Turn it on.** Click the round switch, or press <kbd>⌘</kbd><kbd>B</kbd>. `tpws` starts as a SOCKS5 proxy on `127.0.0.1`.
2. **Route your traffic.** Keep *System proxy* on, on the Overview page, so Safari, Chrome, and other apps use the bypass. For apps that ignore the proxy setting, use *Transparent mode*: in **Settings → Advanced**, click **Install Helper…**, then turn the mode on.
3. **Check a blocked site.** Type its address under *Check a site*. If it still does not open, use **Find a Strategy** (the magic wand on the Strategies page), save the strategy that works, and select it.

To touch only some sites, switch *Sites* to **My list** and add them on the Sites page.

**Discord:** the site and the chat can open, but ZapretMac does not help voice channels and calls. They use UDP, which the bypass cannot handle.

## No internet?

After a power cut, or if anything else went wrong, your Mac may still send its traffic to ZapretMac while ZapretMac is not running. Then no site opens.

- **Open ZapretMac again.** It puts your earlier proxy settings back.
- **Or turn the proxy off yourself:** open **System Settings → Network**, click the network you use, then **Details… → Proxies**, and turn off **SOCKS proxy**. If you use *My list*, turn off **Automatic proxy configuration** too.

To have this happen by itself after a restart, turn on **Open at login** in **Settings → General**.

## Uninstall

Do these steps in order, before you delete the app.

1. **Turn the bypass off.** Your earlier proxy settings come back.
2. **Remove the helper**, if you ever used Transparent mode: **Settings → Advanced → Remove Helper**. A downloaded copy asks for an administrator password.
3. **Remove the encrypted DNS profile**, if you added one: **System Settings → General → Device Management**, select **Encrypted DNS (…)**, and remove it.
4. Turn off **Open at login** in **Settings → General**.
5. Quit ZapretMac and move it to the Trash. A downloaded copy is in `/Applications`, a copy you built in `~/Applications`.

To also delete your settings, strategies, and site lists, run this in Terminal:

```bash
rm -rf ~/Library/Application\ Support/ZapretMac ~/Library/Caches/com.gorlev.zapretmac ~/Library/HTTPStorages/com.gorlev.zapretmac ~/Library/HTTPStorages/com.gorlev.zapretmac.binarycookies
defaults delete com.gorlev.zapretmac
```

**If you only drag the app to the Trash,** these stay behind:

- the Transparent-mode helper, installed on your Mac with administrator rights,
- the encrypted DNS profile, which keeps changing the DNS of the whole Mac,
- your settings and lists, in the folders above,
- the proxy setting, if the bypass did not stop properly (see [No internet?](#no-internet)).

To remove the helper or the profile later, install ZapretMac again and follow the steps above.

## Privacy and safety

- **Everything stays on your Mac.** There are no analytics, no account, and no server. Settings and lists live in `~/Library/Application Support/ZapretMac`.
- **Your system is put back.** The previous proxy setting returns when the bypass stops, when the app quits, and also when it crashes or is force-quit. If macOS wants a password for that, ZapretMac asks before it quits, and opens again once after a crash to ask. After a power cut, see [No internet?](#no-internet). If you entered ZapretMac's address in System Settings yourself, it is turned off and on together with the bypass. Transparent mode's `pf` rules are removed the same way.
- **The app itself connects only for** list downloads you add, the sites you test (with a DNS lookup of them), encrypted DNS, the strategy watch, and a daily check for a new release on GitHub, which is downloaded only when you click. You can turn off the last two in **Settings → General**.
- **Wi-Fi names** count as location in macOS, so it asks for permission when you save a Wi-Fi network. ZapretMac reads only the name, keeps it on your Mac, and never asks for your position.
- **A problem report** goes nowhere by itself. Site names, IP addresses, Wi-Fi names, and your name are taken out before you see it.
- **Built from source.** The repository contains no prebuilt binaries; `tpws` is compiled from the vendored zapret sources.

<details>
<summary><b>Every connection the app makes itself</b></summary>

- **Lists:** the subscriptions and suggested lists you add, refreshed daily.
- **Check a site and Find a Strategy:** the sites you type. To tell what kind of block it is, also a DNS-over-HTTPS lookup of them (Cloudflare, Google, or Quad9).
- **Encrypted DNS:** while **Settings → Advanced** is open, `iana.org`, `example.com`, or `example.net`, to see whether this Mac's DNS lookups are encrypted, and the DNS provider you choose when you set one up.
- **Transparent mode:** while it is on, a connection attempt about once a minute to `192.0.2.1`, an address no server has, to see whether traffic reaches `tpws`. Nothing is sent over it.
- **Strategy watch:** while the bypass is on, one or two sites you have checked before, about every 30 minutes. When one stops opening, it also opens `iana.org`, looks the site up over DNS-over-HTTPS, and tries your strategies on it.
- **New release check:** once a day, GitHub's public API, with nothing about you in the request.
- **Update:** when you click **Update Now…**, the signed update list and the new version, both from GitHub.

</details>

## Limitations

- **Antivirus and VPN apps** that filter web traffic, such as Kaspersky, can take connections over before Transparent mode sees them. ZapretMac tells you when that happens; use the system proxy then.
- **No Discord voice or calls.** Discord's site and chat can open, but voice channels and calls use UDP, which ZapretMac does not help. The same goes for other calls and games that use UDP.
- **TCP only.** zapret's `nfqws`, which handles UDP and QUIC, does not run on macOS. Transparent mode blocks QUIC (HTTP/3) instead, so browsers fall back to TCP.
- **Strategies depend on your network.** What works on one provider may not work on another, which is what *Find a Strategy* is for.
- **Automatic site list** works with *My list*, in every mode: SOCKS5, system proxy, and Transparent mode. With *All sites* every site already goes through the bypass, so there is nothing to add.
- **DNS and IP blocks** cannot be bypassed by `tpws`. *Find a Strategy* tells you when that is the problem. For a DNS block, set up encrypted DNS in **Settings → Advanced**.

## How it works

```
                 ┌─────────────────── ZapretMac.app ────────────────────┐
  Browser ──►    │  SOCKS5 / PAC  ──►  tpws      ──►  reshaped          │  ──►  Internet
  Any app ──►    │  pf redirect   ──►  (zapret)       first packets     │
                 └──────────────────────────────────────────────────────┘
```

| Mode | How traffic reaches `tpws` | Needs admin rights |
|---|---|---|
| SOCKS5 | Apps you configure connect to `127.0.0.1:<port>` | No |
| System proxy | macOS proxy settings, set with `networksetup`; with *My list*, a local PAC file | Only if macOS asks for it |
| Transparent | `pf` redirects outgoing TCP 80/443 to `tpws` | To approve the helper once; a downloaded copy asks again after each update |

**Transparent mode in detail.** In a copy you build, a small helper, `ZapretMacHelper`, is registered with `SMAppService` and approved by you in **System Settings → General → Login Items**. It runs `tpws` as root and loads its rules into its own `pf` anchor, `com.apple/zapretmac`. ZapretMac never edits `/etc/pf.conf`. The rules are removed when the bypass stops, when the app quits, and as soon as it crashes. The helper accepts connections only from a ZapretMac signed by the same team, and only runs `tpws` with arguments it has checked.

A downloaded copy installs the helper with an administrator password instead, into `/Library/PrivilegedHelperTools/com.gorlev.zapretmac.localhelper`, where only root can change it, with a LaunchDaemon of the same name. It accepts connections only from the exact app version that installed it, by its code hash. Before you delete ZapretMac, click **Remove Helper** in **Settings → Advanced** to remove both (see [Uninstall](#uninstall)).

## Development

<details>
<summary><b>Code and checks</b></summary>

```
Sources/
  ZapretMac/          the app (SwiftUI): pages, engine, menu bar, settings
  ZapretMacKit/       rules and data logic with no UI: tpws commands, pf rules, lists, scans
  ZapretMacHelper/    the privileged helper for Transparent mode (Foundation only)
Tests/ZapretMacKitTests/   unit tests (Swift Testing)
Localization/         translations, one JSON file per language
Icon/                 the app icon (Icon Composer) and accent color
Vendor/zapret/        zapret's sources; tpws is built from here
tools/                self-test, snapshots, layout checks, localization tools
docs/                 product brief, user stories, design notes
```

| Check | Command |
|---|---|
| Unit tests | `swift test --scratch-path ~/Library/Developer/ZapretMac/test-build` |
| Self-test (the app's real functions against a temporary store) | `tools/selftest.sh` |
| Force-quit test (no proxy is left behind) | `tools/guard-test.sh` |
| `tpws` and its [retry](Vendor/zapret/PATCHES.md), against a pretend filter | `tools/tpws-test.py` |
| Screenshots of every page, light and dark | `tools/snap.sh` |
| In-app update, end to end with a throwaway key | `ZM_SLOT=1 tools/update-test.sh` |
| Layout grid | `tools/grid-lint.sh` |
| Alignment, measured in the screenshots | `swift tools/check-layout.swift /tmp/ZapretMac-shots/*-layout.json` |
| Translations | `python3 tools/l10n.py check` |

Test runs, snapshots, and the self-test use a store in `/tmp` and never touch your real data.

Every push to `main` and every pull request runs the unit tests, the translation and layout checks, and a build on GitHub Actions.

</details>

## Languages

English, Türkçe, Deutsch, Español, Italiano, Français, Português (Brasil), and Русский. ZapretMac follows your Mac's language, or the one you choose for it in **System Settings → General → Language & Region → Applications**. To improve a translation, see [Localization/BRIEF.md](Localization/BRIEF.md) for the tone and terms.

## Contributing

Bug reports, strategy reports, translations, and code are welcome: read [CONTRIBUTING.md](CONTRIBUTING.md), ask in [Discussions](https://github.com/gorlev/ZapretMac/discussions), or open an [issue](https://github.com/gorlev/ZapretMac/issues/new/choose). A problem report from the **Help** menu makes a bug easier to find. Report security problems [privately](SECURITY.md).

## Acknowledgements and license

The bypass itself is the work of **[zapret](https://github.com/bol-van/zapret)** by bol-van. ZapretMac is not affiliated with the zapret project. On an iPhone or iPad, use its sibling, **[Zapret for iOS](https://github.com/gorlev/Zapret-iOS)**: both share the strategies, site lists, Find a Strategy, and translations.

Released under the [MIT License](LICENSE). The vendored [zapret](Vendor/zapret/LICENSE.txt) is MIT-licensed too, and so is [Sparkle](https://sparkle-project.org), which installs updates. You are responsible for following the laws that apply where you use it.
