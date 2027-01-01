# Changelog

All notable changes to ZapretMac are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.2.0] - 2027-01-01

### Added

- **Transparent mode in the downloaded app.** You no longer have to build ZapretMac yourself. **Install Helper…** in **Settings → Advanced** asks for an administrator password. The helper works only with the exact version that installed it, so ZapretMac asks you to update it after each update. Before you delete ZapretMac, remove the helper there.

- **Blocked sites open on the first visit.** With **Add blocked sites automatically** on, a site that does not answer within a fraction of a second is also tried with your strategy, without a reload. If that works, the site is added to the list. Before, it had to fail three times within a minute.

- **Add blocked sites automatically** also works in Transparent mode.

- **A Mac that needs a password to change its proxy keeps its internet.** Turning the bypass off or quitting puts the proxy settings back first. If you cancel the password, ZapretMac keeps running and says why. After a crash it opens again once and asks.

- **Transparent mode comes back by itself** after you update its helper, and after **Find a Strategy**, which now works in Transparent mode too. Overview and the menu bar say why it is off and have a button to update the helper.

- **The welcome screen** says when a site is blocked through DNS and offers encrypted DNS. It also offers **Open at login**, so sites open after a power cut.

- **Transparent mode is easier to find.** Overview shows it under the system proxy, with a button that opens its settings.

- **A warning when Transparent mode has no effect.** Antivirus and VPN apps can take over web traffic before ZapretMac gets it. ZapretMac now notices, says so, and offers the system proxy instead.

### Fixed

- **The internet keeps working after ZapretMac stops:**
  - When it crashes or is force-quit, your earlier proxy settings come back at once, not at the next launch.
  - When you entered its proxy in System Settings yourself, that proxy goes off with the bypass and comes back with it.
  - When a network service was renamed while the bypass was on, its proxy goes off too.
- **Turning the bypass on and off:**
  - "Address already in use" no longer appears shortly after Transparent mode was on. ZapretMac waits until macOS frees the port, which can take a minute.
  - Apps use the system proxy only once `tpws` runs, so sites stay reachable while it starts.
  - Turning the bypass off right after turning it on no longer leaves it shown as on.
- **Sites added automatically:**
  - They are also found with the system proxy. Before, unlisted sites never went through `tpws`, so it could not notice that they were blocked.
  - They keep opening in Transparent mode once My list has a site.
- The packet filter rules are removed when macOS stops the helper while Transparent mode is on.

## [1.1.0] - 2026-12-30

### Added

- **Welcome screen.** The first launch opens the window and shows in a short animation how ZapretMac gets past the filter. Then it sets things up in three steps: choose the system proxy, turn the bypass on, and try a blocked site. Open it again with **Help → Welcome to ZapretMac** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>1</kbd>). It does not appear after an update.
- **Keep in the menu bar when the window closes**, in **Settings → General**. On by default; when it is off, closing the main window quits ZapretMac.
- **Block QUIC (HTTP/3)** in Transparent mode, in **Settings → Advanced**. On by default. `tpws` handles TCP only, so browsers are made to fall back to connections it can treat. Other apps that use UDP port 443 are blocked too while Transparent mode is on.
- **Encrypted DNS** in **Settings → Advanced**, for sites blocked through DNS. ZapretMac makes a configuration profile for Cloudflare, Google, or Quad9, and you install it in System Settings. A button leads there wherever a DNS block is found, and from the Bypass menu (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>E</kbd>). It applies to the whole Mac and stays until you remove the profile.
- **Updates inside the app.** Once a day, ZapretMac asks GitHub for the newest version and tells you when there is one. In a downloaded copy, **Update Now…** shows what is new, installs it after your click, and reopens ZapretMac with the bypass on or off as it was. Every update is checked against the release key first. A copy signed with your own certificate gets a link to the release page instead. Check at any time with **ZapretMac → Check for Updates…** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>U</kbd>), or turn the daily check off in **Settings → General**. Version 1.0.0 has no updater, so install this version by hand once.
- **Problem report.** **Help → Problem Report…** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>R</kbd>) makes a text for a bug report with your settings, the last check and scan, and the end of the log. Site names, IP addresses, Wi-Fi names, and your name are taken out, and nothing is sent: you read it, then copy or save it.
- **VoiceOver.** ZapretMac says when the bypass turns on, turns off, or fails, and what a site check or a scan found. Controls on every page are read with their name and state.
- **Backup.** Export your settings, strategies, sites, and subscriptions to one file (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>E</kbd>), and import it on this or another Mac (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>I</kbd>), adding to what is there or replacing it. Every value in the file is checked first. Transparent mode and network sharing are never changed by an import.
- **Strategy watch.** While the bypass is on, ZapretMac opens one or two of your sites about every 30 minutes. When a site that used to open stops opening, it confirms the failure, tries your other strategies, and suggests one that works, in a notification, on Overview, and in the menu bar panel. It switches by itself only if you allow it in **Settings → General**. Check at any time with **Bypass → Check Strategy Now** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>K</kbd>). In Transparent mode it reports the problem but cannot look for another strategy.
- **Settings per network**, in **Settings → Networks** (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>K</kbd>). Give a Wi-Fi network its own strategy, or turn the bypass on or off there; your general settings come back when you leave it. macOS treats Wi-Fi names as location, so it asks for permission when you add your first network. ZapretMac reads only the name and never your position.
- **Shortcuts.** Five actions for Shortcuts, Spotlight, and Siri: turn the bypass on, turn it off, toggle it, read its status, and choose a strategy. They start ZapretMac in the background when it is not running.

### Changed

- **Check a site** and **Find a Strategy** open `http://` addresses too. When an address leads to an unrelated site, as block pages do, it counts as not open and ZapretMac names the other site. Lists and updates still need `https://`.
- The Mac stays awake while **Find a Strategy** runs. The display can still turn off.
- ZapretMac opens in the menu bar, with no window. The Dock icon shows only while a window is open. Opening the app again from Finder or Spotlight shows its window.
- Menu commands that open a sheet are unavailable while another sheet is open.
- Overview is calmer. The power button is smaller, the live counts sit on one line and show only while the bypass is on, and the site check fits in the window without scrolling. The On/Off button in its toolbar is gone; use the power button or <kbd>⌘</kbd><kbd>B</kbd>.
- Strategy cards are shorter, so more of them fit on screen. Point at a card to see its full flags.
- On the Sites page, **Add blocked sites automatically** shows only when Sites is set to My list, where it has an effect. Your choice is kept.

### Fixed

- Transparent mode could not start in 1.0.0: macOS refused its packet filter rules because of their order. The installed helper must be updated as well: restart the Mac, or remove the helper and install it again in **Settings → Advanced**. ZapretMac says so when it finds an older helper.
- A system proxy error no longer stays on screen after the proxy is turned off.
- Overview no longer looks as if everything works when the bypass is on but the system proxy is off. It says that apps do not use the bypass yet, with a **Use as System Proxy** button.
- Buttons, the strategy menu, and status text in the accent color are easier to read in dark mode, and links on the Sites page follow the accent color.
- The Sites row in the menu bar panel shows its name in every language.

## [1.0.0] - 2026-11-25

First public release.

### Added

- One switch for the bypass in the window, in the menu bar panel, and through a global shortcut.
- Three ways to route traffic: a local SOCKS5 proxy, the macOS system proxy (with a PAC file for listed sites only), and Transparent mode over IPv4 and IPv6 in builds from source.
- Ten built-in strategies, an editor for your own, and **Find a Strategy**, with a thorough scan based on zapret's `blockcheck.sh`.
- Block diagnosis that tells DNS blocks, IP blocks, and site-name filters apart.
- Site lists with exclusions, IP ranges, subscriptions refreshed daily, suggested community lists, and automatic adding of blocked sites.
- Sharing the bypass with other devices on the same network, with a QR code.
- A site check, a live log, and statistics.
- Eight languages: English, Turkish, German, Spanish, Italian, French, Brazilian Portuguese, and Russian.
- Disk images for Apple silicon, Intel, and both.

[Unreleased]: https://github.com/gorlev/ZapretMac/compare/v1.2.0...HEAD
[1.2.0]: https://github.com/gorlev/ZapretMac/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/gorlev/ZapretMac/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/gorlev/ZapretMac/releases/tag/v1.0.0
