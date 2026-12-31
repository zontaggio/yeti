# Yeti: the spec
A Mac browser with side tabs. Light because tabs sleep; good-looking because there is little in it.

## Decisions
| | Choice | Why | What would change it |
|---|---|---|---|
| Engine | the system WebKit | no engine to ship, patched by Apple | one essential task that fails only in WebKit |
| Shell | Swift + AppKit | same memory as Rust and Go, every API | — |
| System | macOS 26 or later | engine fixes arrive with the system | — |
| Distribution | outside the App Store | two WebKit features it uses are private | — |

## What it does
- **Sidebar:** pinned tabs on top, loose ones below, "on ice" at the end. Drag to reorder and pin. ⌘S hides it; the left edge brings it back. While hidden, the address stays at the top.
- **Groups:** a name, one of 8 colors, open or closed. A closed group still shows the tab in use. Drag tabs in and out, or the whole group. Pinned tabs have no group. A group ends with its last tab.
- **One box (⌘T, ⌘L):** tabs, history, address, search and commands. Nothing typed leaves the Mac before Return.
- **Sleep:** after 30 min idle; 10 on low power; 5 on a memory warning; at once when critical. A pure rule in `SleepPolicy.swift`.
- **Never sleeps:** on screen, playing sound, using camera or microphone, downloading, holding unsent text or files, talking to a popup, reached from a form or sign-in, loading, or not answering.
- **Wakes with:** history, scroll, sessionStorage, a picture while it loads, and the same sentence in the same place. Session and sentence stay in memory; the picture is on disk, in the app's folder.
- **On ice:** a loose tab idle for 12 h goes to the yeti. Nothing is closed.
- **Themes:** 10, each light and dark. Moving down the list previews them; Esc gives up.
- **Appearance (⌘,):** theme, light or dark, accent, background, corners, density, page frame, page tint, motion. Each change shows at once; Reset undoes them all.
- **The yeti:** one flat shape in the text color, two eyes in the accent. He shuts them while he keeps tabs. No other expression.
- **Effects:** a page put away folds into the sidebar and unfolds when it comes back. A new theme opens as a circle. Nothing plays with Reduce Motion on. Metal loads on the first fold and leaves 4 s after the last.
- **Extensions:** straight from the Chrome Web Store, with permissions explained first. With none installed, nothing loads. Yeti adds a small file to each package with Chrome APIs that WebKit lacks; not all of them exist.
- **Blocker:** EasyList, EasyPrivacy and the list for the Mac's language, refreshed every 4 days and compiled by a separate process that then ends. A short built-in list covers the first minutes. One click turns it off for a site.
- **Private windows (⇧⌘N):** their own cookies, in memory. No history, no saved session, no extensions.
- **Import:** pinned tabs, spaces and folders from Arc; bookmarks and history from Chrome and its relatives; any bookmarks file.
- **Agents:** off by default. Each works in a group and a cookie jar of its own, and is asked about by name. A tab dragged into its group is lent for one site: it can read, and asks before it acts. See [agents.md](research/agents.md).
- **Updates:** a signed list in the GitHub release. Yeti checks the signature, sets the new copy aside and swaps it in as it quits. Only copies in Applications do this.
- **Long sessions:** WebKit's graphics process is renewed before it runs out of surfaces, when nothing is playing. A page that keeps crashing is stopped, not reloaded forever.
- **Also:** quarantined downloads, reopen tab, find on page, zoom, print, full screen, VoiceOver, default browser, clear data.

## Before it can be your only browser
1. **Passkeys.** They need an entitlement Apple gives only to organization accounts.
2. **Passwords.** 1Password and Bitwarden open as extensions, but unlocking and filling are untested. Reaching the 1Password app requires a signed Yeti.
3. **Seven days of real use** with no backup browser: popup sign-ins, video calls, uploads, banking, Netflix.
4. **Long sessions.** Another developer saw WebKit lose video and canvas after 17 h. The protection is in; the 48 h test is not finished.

## Next, in this order
A small window to peek at links · Spaces with separate logins · the same tabs in several windows · waking on hover.

## Budgets
| | Ceiling |
|---|---|
| Installed app | 10 MB |
| At rest | 45 MB |
| Six sites, one on screen, the rest asleep | 300 MB |
| Settings | 12 |

House rule: one setting in, one setting out.
