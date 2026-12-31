<img src="art/mark/icon.png" width="112" alt="The Yeti icon">

# Yeti

**YET another Internet browser.** A Mac browser with side tabs: light because tabs sleep, good-looking because there is little in it. Swift, AppKit and the WebKit already in your system. 1 MB.

![A page folds into the sidebar and unfolds when it comes back](docs/effects/fold.gif)

## What it does
- **Side tabs:** pinned on top, loose below, forgotten ones "on ice". Nothing closes by itself.
- **Tab groups:** name them, color them, fold them. Links opened from a group stay in it. ⌃⌘G starts one, and one command groups tabs by site.
- **Tabs that sleep:** after 30 idle minutes a page leaves memory. It comes back to the same place, with its history. It never sleeps while playing sound, using the camera, downloading or holding unsent text.
- **One box for everything (⌘T):** tabs, history, addresses, search and commands.
- **10 themes**, light and dark, plus your own accent, corners, density, background and page frame. Press ⌘, and watch the window change.
- **Chrome Web Store extensions**, with permissions explained before you install.
- **Blocks ads and trackers** with the full [EasyList and EasyPrivacy](https://easylist.to), kept up to date.
- **Private windows**, bookmarks, history, and import from Arc, Chrome or a bookmarks file.
- **Your AI agent can use it.** There is no AI inside. Claude Code, Codex or a script gets a group of tabs of its own.
- **Updates itself** from signed releases. No account, no telemetry.

![Tab groups in the sidebar](docs/photos/window-dark.png)

![The 10 themes, light and dark](docs/photos/themes.png)

<img src="docs/photos/appearance-light.png" width="420" alt="The Appearance panel">

## For agents
Turn on **Agents › Let agents connect**, then copy the setup from the same menu. For Claude Code it is one line:

```sh
claude mcp add --scope user yeti -- /Applications/Yeti.app/Contents/MacOS/Yeti mcp
```

Any app that speaks MCP works the same way: Codex, Cursor, T3 Code and others. The menu copies the setup for Codex, and a JSON block for the rest. The program is `/Applications/Yeti.app/Contents/MacOS/Yeti` and its one argument is `mcp`. In T3 Code, one entry serves every agent it runs.

![An agent asks the person to sign in, and waits](docs/photos/agent-dark.png)

- **Its tabs have none of your sign-ins.** To let it use a site as you, drag a tab into its group. That lends one site. It can read; before it presses or types, Yeti asks you.
- **It works out of sight** while you keep your tab. When it needs you, it brings up the page with a Done button.
- **Stop it with one click** on its group. The group's menu shows what it did.
- **Nine small tools**, near 1,000 tokens in all. After an action it gets only what changed.
- **No MCP? Use the shell:** `Yeti do open example.com`.

[Why it works this way, and its limits](docs/research/agents.md).

## How much it weighs
Mac mini M6, medians of 3 rounds, against Chrome with a clean profile:

| | Yeti | Chrome |
|---|---|---|
| Empty | 20 MB | 272 MB |
| Window on screen | 111 ms | 286 ms |
| 6 sites awake | 922 MB | 1,136 MB |

With four of the six sites asleep, Yeti went down to 208 MB. [Method, limits and every round](docs/research/bench.md).

## Get it
[Download the latest release](https://github.com/zontaggio/yeti/releases/latest) and drag Yeti to Applications. It needs Apple Silicon and macOS 26 or later. It is not notarized by Apple, so the first time macOS refuses to open it: go to **System Settings › Privacy & Security** and choose **Open Anyway**.

## Build it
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
| `Groups.swift` | tab groups |
| `Extensions.swift` | installs and updates extensions, and connects them to Mac apps |
| `Effects.swift`, `Sheet.metal` | the fold and the theme circle |
| `Theme.swift`, `Look.swift`, `Appearance.swift` | colors, sizes and the panel that changes them |
| `Agents.swift`, `Agent.swift` | let agents in, and what each may do |
| `AgentTools.swift`, `AgentPage.swift`, `Bridge.swift` | the nine tools, how a page is read, and `Yeti mcp` |
| `Blocker.swift`, `Filters.swift` | the blocker, and EasyList turned into WebKit's rules |
| `Import.swift`, `Updates.swift`, `Endurance.swift` | import, signed updates, and staying healthy for days |
| `Yeti.swift` | the yeti: one shape and two eyes |

More: [research](docs/RESEARCH.md) · [spec](docs/SPEC.md) · [engine](docs/research/engine.md) · [agents](docs/research/agents.md) · [photos](docs/photos) · [the mark](art/mark)

## Not yet
This is version 0.2. It lacks passkeys, and has not had long daily use. The blocker does not remove YouTube's ads. Import from Arc was tested only with a made-up profile. Not every Chrome extension works, because WebKit does not have all the APIs.

1Password installs and opens, but unlocking, filling and connecting to its Mac app are untested. That connection [needs a signed browser](https://support.1password.com/additional-browsers/) in Applications:

```sh
SIGN="Apple Development" ./app/build.sh && cp -R app/build/Yeti.app /Applications/
```

## License
[MIT](LICENSE). The filter lists are fetched from [EasyList](https://easylist.to) under their own license and are not part of this repository. Yeti is not affiliated with Google, 1Password or The Browser Company.
