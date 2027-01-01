# ZapretMac design plan

## Archetype
Sidebar window plus a menu bar extra (the main entry point: the on/off switch and strategy without opening the window). Settings window with five tabs: General, Networks, Appearance, Advanced, About.

## Information architecture
- Overview: the switch, status with one line of live counts, setup (strategy, scope, system proxy, Transparent mode), site check, recent sites
- Strategies: built-in and custom strategy cards; editor sheet
- Sites: Sites to Unblock / Never Touch, as domains or IP addresses, with subscriptions and the automatic list
- Log: live tpws output

## Command map
| Action | Menu | Shortcut |
| --- | --- | --- |
| Settings | ZapretMac | ⌘, |
| Check for Updates… | ZapretMac | ⇧⌘U |
| New Strategy… | File | ⌘N |
| New Strategy from Clipboard | File | ⌥⌘V |
| Add Sites… | File, Sites toolbar | ⇧⌘N |
| Add Subscription… | File | ⌥⌘N |
| Update All Subscriptions | File | ⌥⌘U |
| Export Backup…, Import Backup… | File | ⇧⌘E, ⇧⌘I |
| Undo, Redo a delete or add | Edit | ⌘Z, ⇧⌘Z |
| Delete selected sites | Edit, Sites toolbar | ⌫ |
| Go to Overview, Strategies, Sites, Log | View | ⌘1 to ⌘4 |
| Turn On, Turn Off | Bypass, menu bar extra, the switch on Overview | ⌘B, and a global one from Settings |
| Check Site | Bypass | ⌘T |
| Find a Strategy… | Bypass | ⇧⌘T |
| Check Strategy Now | Bypass | ⇧⌘K |
| Use as System Proxy | Bypass, menu bar extra | none |
| Add Blocked Sites Automatically | Bypass | ⌥⌘A |
| Clear Automatically Added Sites | Bypass | none |
| Networks | Bypass | ⌥⌘K |
| Encrypted DNS | Bypass | ⌥⌘E |
| Copy tpws Command | Bypass, Log toolbar | none |
| Welcome to ZapretMac | Help | ⇧⌘1 |
| Problem Report… | Help | ⇧⌘R |

## Empty states
- Sites: "No Sites Yet" with what to add; Never Touch: "Nothing Excluded" with why to add.
- Log: "No Output Yet: turn the bypass on".
- Overview off: grey switch, no counts, one line on what the switch does.
- Strategies: never empty (ten built-in); "Yours" shows a New Strategy card.

## On, but not in use
- The bypass runs but the system proxy is off: Overview says apps do not use it yet and offers Use as System Proxy. It informs, it does not warn: some people set their browser by hand.

## Feeling
Confident. One big switch, a clear on/off state in teal, plain words, and a site check that shows whether it works.

## Custom parts and why
- The round power switch on Overview: the app's one job, so it gets the most weight on the page.
- Strategy cards: each strategy needs a name, a sentence, and its flags side by side to compare.
