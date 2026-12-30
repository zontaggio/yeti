# Yeti

**YET another Internet browser.** A Mac browser with side tabs: light because tabs sleep, good-looking because there is little in it. Swift, AppKit and the WebKit already in your system. 1.1 MB.

![A page folds into the sidebar and unfolds when it comes back](docs/effects/fold.gif)

## What it does
- **Side tabs:** pinned on top, loose below, forgotten ones "on ice". Nothing closes by itself.
- **Tabs that sleep:** after 30 idle minutes a page leaves memory. It comes back to the same place, with its history. It never sleeps while playing sound, using the camera, downloading or holding unsent text.
- **One box for everything (⌘T):** tabs, history, addresses, search and commands.
- **8 themes**, light and dark, previewed live: press ⌘T and type `theme`.
- **Chrome Web Store extensions**, with permissions explained before you install.
- **A built-in tracker blocker.** No account, no telemetry, no AI.

![The 8 themes, light and dark](docs/photos/themes.png)

## How much it weighs
Mac mini M6, medians of 3 rounds, against Chrome with a clean profile:

| | Yeti | Chrome |
|---|---|---|
| Empty | 20 MB | 272 MB |
| Window on screen | 111 ms | 286 ms |
| 6 sites awake | 922 MB | 1,136 MB |

With four of the six sites asleep, Yeti went down to 208 MB. [Method, limits and every round](docs/research/bench.md).

## Run it
You need Apple Silicon, macOS 26 or later, and Xcode 27 with the Metal Toolchain.

```sh
./app/build.sh && open app/build/Yeti.app
./app/test.sh   # end-to-end tests against a local server
```

## Inside
| File | Role |
|---|---|
| `SleepPolicy.swift` | decides who may sleep; a pure rule |
| `Tab.swift` | sleeps, wakes and returns to the same sentence |
| `Browser.swift` | joins window, tabs, themes and commands |
| `Sidebar.swift`, `CommandBar.swift` | draw the sidebar and the box |
| `Extensions.swift` | installs and updates extensions, and connects them to Mac apps |
| `Effects.swift`, `Sheet.metal` | the fold and the theme circle |
| `Theme.swift`, `Look.swift` | colours and sizes |
| `YetiArt.swift` | the yeti and his gestures |

More: [research](docs/RESEARCH.md) · [spec](docs/SPEC.md) · [engine](docs/research/engine.md) · [photos](docs/photos) · [the art](art/astra/NOTES.md)

## Not yet
This is version 0.1. It lacks passkeys and automatic updates, and has not had long daily use. Not every Chrome extension works, because WebKit does not have all the APIs.

1Password installs and opens, but unlocking, filling and connecting to its Mac app are untested. That connection [needs a signed browser](https://support.1password.com/additional-browsers/) in Applications:

```sh
SIGN="Apple Development" ./app/build.sh && cp -R app/build/Yeti.app /Applications/
```

## License
[MIT](LICENSE). Yeti is not affiliated with Google, 1Password or The Browser Company.
