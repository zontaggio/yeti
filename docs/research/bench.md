# Measurements: Mac mini M6, 32 GB, macOS 27.2.1, 30 December 2026
`phys_footprint` summed over every process of the app, WebKit's included. Tool: `spike/bench/measure.swift`.

## Yeti against Chrome
Chrome with a clean profile, 3 rounds. Six sites: Wikipedia, GitHub, The Verge, Hacker News, YouTube and BBC.

| | Yeti | Chrome |
|---|---|---|
| Empty, 10 s | 20 / 20 / 20 MB | 235 / 272 / 273 MB |
| Window on screen | 129 / 111 / 104 ms | 286 / 269 / 303 ms |
| Six sites awake, 11 s | 935 / 922 / 895 MB | 1230 / 1047 / 1136 MB |
| Six sites, 20 s | 467 / 450 / 425 MB, four just asleep | 1174 / 1024 / 1109 MB |

In 2 longer rounds of Yeti, memory was fully returned near 30 s: 208 MB with four asleep. In the other round The Verge was still loading and stayed awake: 466 MB. BBC did not sleep in any of these rounds. In an earlier version, with the six sites hidden for 3 min and five asleep, memory went from 1056 to 164 MB (1 round).

How to read it:
- The test forced sleep as if memory were critical. In normal use a tab waits 30 min.
- Chrome also has a memory saver, which was not tested.
- Yeti blocks trackers and Chrome does not, which helps Yeti with pages awake.
- The window was covered during the runs, for both.
- "Empty" used the release build; the six sites used the unoptimised test build of the same code.

## Weight of extensions
Each one alone, at rest, 10 s:

| Extension | Total memory |
|---|---|
| none | 20 MB |
| Dark Reader | 72 MB |
| uBlock Origin Lite | 345 MB the first time, then 150 MB |
| Bitwarden | 165 to 167 MB |
| 1Password | 219 MB |

## Effects
Slowest frame of the fold: 1.1 ms of GPU at 2480×1600, measured off screen.

## Choosing the shell
Blank page, 2 s, 3 rounds each (the first is cold):

| Shell | Binary | Total memory | Shell only | Window |
|---|---|---|---|---|
| Rust (objc2) | 303 KB | 83 / 57 / 58 MB | 24 MB | 382 / 143 / 156 ms |
| Swift | 55 KB | 83 / 58 / 58 MB | 24 MB | 310 / 162 / 148 ms |
| Go (cgo) | 1.4 MB | 84 / 59 / 59 MB | 25 MB | 325 / 169 / 163 ms |

The same six sites, 9 s, 2 rounds:

| | Total memory | Processes |
|---|---|---|
| Rust | 902 / 802 MB | 12 / 11 |
| Swift | 906 / 770 MB | 12 / 11 |
| Go | 935 / 768 MB | 12 / 11 |
| Chrome (clean profile) | 1324 / 1162 MB | 40 / 30 |

Limits: one machine, real network, no blocker, and other network traffic at the time. The shells hold the six pages in a bare window, while Chrome is a whole browser.
