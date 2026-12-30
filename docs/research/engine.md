# Engine and native stack for Yeti (macOS first)

Checked 30 December 2026. SDK macOS 27.2, this Mac runs macOS 27.2.1.
How to read it: every claim has a source. "(inference)" is my reasoning. "unverified" means I could not confirm it. Maker measurements are marked "maker". WebKit source was read on `main` at one commit, not on Apple's shipping branch, so details may differ in 27.2. Nothing was built or run. "SDK" means the header installed on this Mac under `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/`.

## Decisions

1. **Engine: system WebKit through WKWebView.** It is the only candidate that adds no engine to the download, is patched by Apple, and is good enough for daily use. Chromium is the fallback only if full Chrome-extension fidelity becomes a hard requirement.
2. **Shell: Swift. AppKit for the window, sidebar and tab list, SwiftUI only for settings and small panels.** Memory does not decide it. API access, passkey signing and existing reference code do.
3. **Minimum system: macOS 27, unless the macOS 26 patch question in section 3 is tested and answered.**
4. **Tab sleep: destroy the web view, keep a small record.** Suspension alone is not a memory lever.
5. **Apply for the passkey entitlement first.** It has an external gate and needs an organization account.
6. **No Servo, no Ladybird, no bundled WebKit.** Look at Servo and Ladybird again in a year.

## 1. Tab sleeping

### Public APIs

| API | Since | What it gives | Limit |
|---|---|---|---|
| `WKWebView.interactionState` | macOS 12 | "back-forward list, currently loaded page, scroll position, form data", settable on another web view (SDK `WKWebView.h` line 552; [docs](https://developer.apple.com/documentation/webkit/wkwebview/interactionstate)) | Opaque. WebKit returns encoded data, and setting it navigates again ([WKWebView.mm](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebKit/UIProcess/API/Cocoa/WKWebView.mm#L1916-L1931)). Vane reports roughly 500-800 bytes (maker, [Suspension.swift](https://github.com/notnaki/vane/blob/3b241a2450dd825413224dae3c9ef8ba6e9f11d1/Sources/Vane/Suspension.swift)) |
| `WKWebView.fetchData(of: .sessionStorage)` / `restoreData` | macOS 26 | Session storage, which is a separate call from `interactionState` (SDK `WKWebView.h`, `WKWebViewDataTypeSessionStorage`) | Newer than most browsers' own code. Behaviour not tested here: unverified |
| `takeSnapshot(with:)` + `WKSnapshotConfiguration` | macOS 10.13 | Picture to show while the page is rebuilt; `snapshotWidth` makes a small one (SDK `WKSnapshotConfiguration.h`) | Only a picture |
| `WKPreferences.inactiveSchedulingPolicy` | macOS 14 | `suspend` is the default for a web view outside a window; pauses JavaScript and layout ([docs](https://developer.apple.com/documentation/webkit/wkpreferences/inactiveschedulingpolicy-swift.property), SDK `WKPreferences.h`) | Saves CPU. The page stays in memory (inference: the docs promise nothing about memory, and the setter only changes process assertions, [WKPreferences.mm](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebKit/UIProcess/API/Cocoa/WKPreferences.mm#L183-L204)). Media, capture and loading are exempt |
| `cameraCaptureState`, `microphoneCaptureState`, `requestMediaPlaybackState` | macOS 12 | Reasons to keep a tab awake (SDK `WKWebView.h`) | |
| `DispatchSource.makeMemoryPressureSource` | | Sleep more when memory is short; used by [Search](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Sleep.swift) and [Detour](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/Detour/Browser/MemoryPressureSleep.swift) | |

WebKit's own memory kill is not a help: an inactive page process is only ended above about 3 GB plus 1 GB per page ([MemoryPressureHandler.cpp](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WTF/wtf/MemoryPressureHandler.cpp#L122-L130)).

### What the state holds, and what is lost

Kept, per frame: URL, referrer, history state object, scroll position, zoom, POST body, form control state ([SessionState.h](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebKit/Shared/SessionState.h)).

Lost:
- The JavaScript heap, timers, sockets, uploads, media position, and the text in editors that are not plain form controls (inference from the list above).
- Session storage, unless copied. Search copies it by script, capped at 512 KB ([Sleep.swift L562](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Sleep.swift#L562-L610)). On macOS 26+ use the public call instead.
- Scroll inside an inner element. Google Docs, Sheets and Notion woke at the top until Search saved it ([Sleep.swift L612](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Sleep.swift#L612)).
- Unsent text: Search says it "can't come back", so it asks the page first and refuses to sleep ([Tab.swift L2999-L3004](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Tab.swift#L2999-L3004)). The Apple header does list form data as restorable; treat that as best effort. The gap between the two was not tested: unverified.
- Position of a paused player ([Sleep.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Sleep.swift)).

### How real browsers do it

**Search** (Swift, WebKit, MIT) is the best reference: [Sleep.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Sleep.swift), [Tab.swift L3005 `sleep`, L3366 `wake`, L3851 `discard`](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Tab.swift#L3005), [PageLimit.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/PageLimit.swift).
- Sleeps after 30 minutes (2 h or 10 min by choice), 5 minutes on a memory warning, at once when critical.
- Never sleeps: on screen, sound, call, download, floating video, typed text, or a page that opened the one on screen.
- Order: ask for typed text, take the picture, copy session storage and inner scroll, check again, save `interactionState`, release the view.
- One tab at a time: doing all of them together "asked for most memory in the very moment there was least".
- Pictures go to disk as JPEG (350 KB to 2 MB). In memory, 30 sleeping tabs cost 36 MB.
- Loading `about:blank` does not free the page: WebKit keeps the old one in the back-forward cache. Only destroying the view does ([Tab.swift L2988-L2996](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Tab.swift#L2988-L2996)).
- A view still held 2 seconds later is closed with the private `_close` ([Tab.swift L186](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Tab.swift#L186-L213)).
- Wake: put the view in a window first, then set the state. Some sites stay blank if they start hidden.
- Pages can share a process, so memory comes back only when the last page in it goes. Count processes, not tabs ([PageLimit.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/PageLimit.swift)).

**Others:** Vane keeps a `Parked` record (title, state, page) with no web view ([Suspension.swift](https://github.com/notnaki/vane/blob/3b241a2450dd825413224dae3c9ef8ba6e9f11d1/Sources/Vane/Suspension.swift)). Lilo stores states in SQLite per space ([InteractionStateStore.swift](https://github.com/Alexays/Lilo/blob/df4cc3f993efd8ccc0184ef5c748c503394c7873/Lilo/Storage/InteractionStateStore.swift)). Browsa for iPhone keeps at most 6 live views, least recently used out first ([WebViewPool.swift](https://github.com/jmaorr/Browsa/blob/01ef8cb4afc2774a50c45946afc06363e2f8d497/Packages/BrowserKit/Sources/BrowserCore/WebViewPool.swift)). Detour shortens the wait to 5 minutes on a warning and sleeps all eligible hidden tabs when critical ([MemoryPressureSleep.swift](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/Detour/Browser/MemoryPressureSleep.swift)).

### Two findings that matter for "lightest"

- **The shell can shrink a lot.** Search went from 66 MB in 3 processes to 40.8 MB in 1 at rest (maker, [PERF-NOTES.md](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/PERF-NOTES.md)). It creates no web view until the first key, and does not touch cookies or proxy settings at launch, because each alone starts a WebKit process. `window.disableSnapshotRestoration()` alone saved about 16 MB. A tab that was never opened costs about 110 KB.
- **SwiftUI was the cost with many tabs.** At 400 tabs, 85-90 % of main-thread time was SwiftUI bookkeeping for the sidebar rows, and most launch allocations came from it (maker, same file). That is why I recommend AppKit for the tab list.

### Risk: long sessions exhaust the GPU process

Detour measured WebKit's shared GPU process leaking graphics surfaces on every hide and show, up to the kernel limit of 16,384. Then canvas and WebGL fail and YouTube stops playing. It took 17 hours, and recurred after 2.5 days. A plain WKWebView showed the same growth and so did Safari 27.0 ([TASK-104](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/backlog/tasks/task-104%20-%20GPU-process-leaks-IOSurfaces-until-the-16384-per-process-limit-WebGL-canvas-die-YouTube-serves-its-anti-bot-poisoned-player-response-403-nonexistent-CDN-hosts.md), [TASK-106](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/backlog/tasks/task-106%20-%20File-a-WebKit-bug-IOSurfacePool-caps-cached-surfaces-by-bytes-only-so-purged-surfaces-exhaust-the-GPU-processs-16384-IOSurface-limit.md), maker). Closing or sleeping views returns part of it. Their final fix counts surfaces and kills the GPU process when idle, using private `_gpuProcessIdentifier` ([TASK-105](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/backlog/tasks/task-105%20-%20GPU-process-recycle-valve-when-the-app-has-been-in-the-background-with-nothing-playing-and-a-WebGL-canary-reports-the-GPU-process-starved-relaunch-it.md)). Whether 27.2 or 27.3 still has it: unverified, and no WebKit bug had been filed when the note was written. **Put a multi-day tab-switching test in the plan.**

## 2. What WKWebView lacks for a third-party browser

| Area | State | Consequence |
|---|---|---|
| **Extensions** | `WKWebExtension` is public since macOS 15.4 ([docs](https://developer.apple.com/documentation/webkit/wkwebextensioncontroller)). The app must supply tabs, windows, popups and permission prompts (SDK `WKWebExtensionControllerDelegate.h`) | Real work, but proven by several browsers |
| Missing Chrome APIs | WebKit's list has no `history`, `downloads`, `identity`, `management`, `idle` or `tabGroups` ([interfaces](https://github.com/WebKit/WebKit/tree/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebKit/WebProcess/Extensions/Interfaces), [namespace](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebKit/WebProcess/Extensions/Interfaces/WebExtensionAPINamespace.idl)). `bookmarks` and `sidePanel` exist but are compiled off by default ([PlatformEnableCocoa.h](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WTF/wtf/PlatformEnableCocoa.h#L1181-L1195)). `offscreen` arrived in [Safari 27.3](https://webkit.org/blog/18661/webkit-features-for-safari-27-3/), which this Mac does not have yet | Browsers inject a compatibility script |
| `webRequest` | Observe only, no blocking (maker, [Lilo COMPATIBILITY.md](https://github.com/Alexays/Lilo/blob/df4cc3f993efd8ccc0184ef5c748c503394c7873/COMPATIBILITY.md)) | Classic uBlock Origin cannot work. uBlock Origin Lite can |
| Extension bugs | A WebSocket opened in an extension worker freezes it for good; so does saving a CryptoKey. Browsa replaces both, and with that 1Password signs in, fills and unlocks (maker, [web-extensions.md](https://github.com/jmaorr/Browsa/blob/01ef8cb4afc2774a50c45946afc06363e2f8d497/docs/web-extensions.md)) | Password managers are the hard case. Budget for a shim or leave extensions out of version 1 |
| **Passkeys** | WKWebView handles them itself ([docs](https://developer.apple.com/documentation/authenticationservices/passkey-use-in-web-browsers)), but only with `com.apple.developer.web-browser.public-key-credential` | See below |
| **iCloud Passwords** | "There is no public way for a browser to ask the Mac's Passwords app for a site's accounts" (maker, [ApplePasswords.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/ApplePasswords.swift)). Search runs Apple's Chrome-extension helper and presents Apple's extension id | Unofficial and fragile, off by default in Search. Do not promise it |
| **DRM** | FairPlay only, no Widevine or PlayReady. Netflix, Disney+, Apple TV+ and BritBox played by hand (maker, [drm.md](https://github.com/jmaorr/Browsa/blob/01ef8cb4afc2774a50c45946afc06363e2f8d497/docs/drm.md)). That test used Browsa's own WebKit build. The notes on Vane report Netflix and Disney+ too (secondary) | Good. Test on system WebKit ourselves |
| **Downloads** | Public `WKDownload` with resume data (SDK `WKWebView.h`, `WKDownload.h`) | Fine |
| **Picture in Picture** | `allowsPictureInPictureMediaPlayback` is iOS and Catalyst only ([docs](https://developer.apple.com/documentation/webkit/wkwebviewconfiguration/allowspictureinpicturemediaplayback)). macOS needs the private `_setAllowsPictureInPictureMediaPlayback:` ([NativePiP.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/NativePiP.swift)) | Private call |
| **Mute a tab** | No public mute in `WKWebView.h`, only pause or suspend media. Search uses private `_setPageMuted:` ([Tab.swift L318](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Tab.swift#L318)) | Private call |
| **Web Inspector** | `isInspectable` only exposes the page to Safari's Develop menu ([docs](https://developer.apple.com/documentation/webkit/wkwebview/isinspectable)). Opening the inspector in the app is private ([Inspector.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Inspector.swift)) | Private call |
| **Safe Browsing** | Public switch, on by default ([docs](https://developer.apple.com/documentation/webkit/wkpreferences/isfraudulentwebsitewarningenabled)). WebKit does the lookup through Apple's private framework ([SafeBrowsingUtilities.mm](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebKit/UIProcess/Cocoa/SafeBrowsingUtilities.mm)) | Free. I saw no entitlement check in that file. In a real ad hoc build: unverified |
| **Web push** | WebKit's push service refuses clients without `com.apple.private.webkit.webpush` ([PushClientConnection.mm](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebKit/webpushd/PushClientConnection.mm#L73-L188)) | **No push for third parties.** Sites can notify only while a page or worker lives, and even that uses private calls ([Notifications.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Notifications.swift)). A sleeping mail or chat tab goes silent |
| **Default browser** | On macOS: declare http and https, then `NSWorkspace.setDefaultApplication(at:toOpenURLsWithScheme:)`; the system asks the user (SDK `NSWorkspace.h`). `com.apple.developer.web-browser` is listed for iOS and iPadOS only ([docs](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser)) | No gate on the Mac |
| **Profiles** | `WKWebsiteDataStore(forIdentifier:)`, list and delete, macOS 14; per-store proxy too (SDK `WKWebsiteDataStore.h`) | Fine. The store is fixed when the view is made, so moving a tab between profiles rebuilds it ([Tab.swift `rehome`](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Tab.swift)) |
| **Content rule lists** | Public, 150,000 rules per list ([parser](https://github.com/WebKit/WebKit/blob/523781ed4de261de8bff4f5caa59ccb5f65fefd4/Source/WebCore/contentextensions/ContentExtensionParser.cpp#L331)). Compiled and enforced in WebKit | Best ad blocking for the weight. No alternation in patterns (maker, [web-extensions.md, item 8](https://github.com/jmaorr/Browsa/blob/01ef8cb4afc2774a50c45946afc06363e2f8d497/docs/web-extensions.md)) |
| **New in macOS 27** | Geolocation prompt, form-submit callback, Global Privacy Control, cookies per URL (SDK; [WebKit blog](https://webkit.org/blog/18325/webkit-features-for-safari-27-0/)) | Another reason for a macOS 27 minimum |

### Passkey entitlement: who can get it

- Apple requires the **Account Holder of an organization's developer account**, a request form and a review. The app must declare http and https, offer a URL field or search at launch, and open the address given ([docs](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential)). So a working first version has to exist before the request (inference). Waiting time: unverified.
- It needs a matching Developer ID provisioning profile inside the app ([Search.passkeys.entitlements](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Search.passkeys.entitlements)).
- **Ad hoc or unsigned builds: no passkeys and no security keys.** Detour measured two gates: without an application identifier the request dies in milliseconds; with one, Apple's service answers "not properly entitled". Its developer has an individual account and put the request on hold ([TASK-313](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/backlog/tasks/task-313%20-%20WebAuthn-security-keys-and-passkeys-dont-prompt-in-Detour-%E2%80%94-find-the-gate-likely-the-web-browser-public-key-credential-entitlement-and-enable-them.md), maker).
- Others did get it: Search (above), and [Ora's entitlements file](https://github.com/the-ora/browser/blob/22ec1607eea3cac9785e03f0e34096bb0ca14c52/ora/Info/ora.entitlements) declares it.
- With the entitlement, one trap: WebKit's passkey offer under a field can leave a request stuck in macOS if the app crashes, which blocks passkeys until the Mac restarts. Search carries the requests itself ([Passkeys.swift](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/Sources/Search/Passkeys.swift), maker).

### Private calls and distribution

App Store apps "may only use public APIs" ([guideline 2.5.1](https://developer.apple.com/app-store/review/guidelines/#2.5.1)). Notarization "is not App Review" ([docs](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)). So ship with Developer ID outside the App Store, and guard each private call with `responds(to:)` as Search does. A later macOS can still remove them.

## 3. Security updates

### Who patches, how fast

| | System WebKit | CEF | Own Chromium fork | Bundled WebKit |
|---|---|---|---|---|
| Who patches | Apple | CEF rebuilds Google's fixes, then we ship | We merge, build, ship | We find, port, build, ship |
| Recent rhythm | WebKit fixes in macOS 27.2 (26 Oct), 27.3 (14 Dec), 27.3.1 (21 Dec) ([Apple](https://support.apple.com/en-us/100100)) | Mac arm64 stable-channel builds on 18, 20, 24, 25 Nov and 3, 3, 5, 14 Dec, none listed since ([index](https://cef-builds.spotifycdn.com/index.html)) | Chrome: new major version every two weeks, weekly fixes ([release cycle](https://chromium.googlesource.com/chromium/src/+/main/docs/process/release_cycle.md)) | See Browsa below |
| Download | 0 | 106-141 MB compressed, minimal package (same index) | One Chrome 159 framework version is 756 MB on this Mac (measured) | 57 MB zipped, 155 MB on disk (maker, [BUNDLING.md](https://github.com/jmaorr/Browsa/blob/01ef8cb4afc2774a50c45946afc06363e2f8d497/Spike/CallAudio/webkit/BUNDLING.md)) |

- Volume: Chrome's 15 December update had [236 security fixes](https://chromereleases.googleblog.com/2026/12/stable-channel-update-for-desktop_0515809033.html), the 17 December one [16, one critical](https://chromereleases.googleblog.com/2026/12/stable-channel-update-for-desktop_01147941507.html). macOS 27.3 lists [30 WebKit Bugzilla entries](https://support.apple.com/en-us/150143). The counts are not comparable, but shipping Chromium clearly means a release at least weekly.
- CEF follows every other Chromium version, and says branch updates are "a manual process", so expect a delay ([CEF branches](https://chromiumembedded.github.io/cef/branches_and_building)). Google recommends the stable channel over extended stable "for any team where security is a primary concern" ([release cycle](https://chromium.googlesource.com/chromium/src/+/main/docs/process/release_cycle.md)).
- CEF also has a product problem. Browsa's trial with CEF 156 found no extensions in its embeddable style, one page per window in its Chrome style, no H.264 or AAC in prebuilt packages, and about 340 MB (maker, [engines.md](https://github.com/jmaorr/Browsa/blob/01ef8cb4afc2774a50c45946afc06363e2f8d497/docs/engines.md)). A proper Chromium browser means building Chromium.
- Bundled WebKit is a trap for a small team. Browsa had to match 30 WebKit CVEs by hand, could not match 6, and found 11 more fixes only on Apple's branch ([SECURITY.md](https://github.com/jmaorr/Browsa/blob/01ef8cb4afc2774a50c45946afc06363e2f8d497/Spike/CallAudio/webkit/SECURITY.md), maker).
- Apple can also patch WebKit between releases with [Background Security Improvements](https://support.apple.com/en-us/102657), if the user leaves them on.

### Weak points of system WebKit

- **We cannot ship an engine fix.** A WebKit bug, security or not, waits for Apple and for the user to update. **This Mac is an example: it is on 27.2.1, so the fixes in 27.3 and 27.3.1 are missing. Update it.**
- **Older macOS may be left behind.** Apple's notes for macOS 26 listed 23 WebKit entries in [26.6.2](https://support.apple.com/en-us/148281) and none in [26.7.2](https://support.apple.com/en-us/149522), [26.7.3](https://support.apple.com/en-us/149719), [26.7.4](https://support.apple.com/en-us/150144) or [26.7.5](https://support.apple.com/en-us/150286). The fixes for Tahoe are in [Safari 27.3](https://support.apple.com/en-us/150149) instead. Detour found Safari 27.0 running its own newer WebKit while the system one stayed older ([TASK-106](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/backlog/tasks/task-106%20-%20File-a-WebKit-bug-IOSurfacePool-caps-cached-surfaces-by-bytes-only-so-purged-surfaces-exhaust-the-GPU-processs-16384-IOSurface-limit.md), maker). If so, WKWebView apps on macOS 26 may render pages with an unpatched engine (inference, **unverified**, Apple documents nothing I could find). On macOS 27 the fixes come with the system update. This is the reason for decision 3.

## 4. Servo and Ladybird today

**Neither can be the only engine.**

- **Servo 0.9.0**, 11 December 2026 ([release](https://github.com/servo/servo/releases/tag/v0.9.0)). Its download page still says ["Please don't log into your bank with Servo just yet!"](https://servo.org/download/), and the Mac app is unsigned. Google Docs now loads, but only with experimental features on, and Cloudflare's check does not pass yet ([blog](https://servo.org/blog/2026/12/11/servo-0.9.0-release/)). It is not light either: average memory in Speedometer 3.1 was 1,063 MB, down from 2,833 (same post, one benchmark, not comparable with our 58 MB blank page). It is a real embeddable Rust library with an LTS release, so it is worth watching.
- **Ladybird 2026.52.1 (alpha)**, 28 December 2026 ([release](https://github.com/LadybirdBrowser/ladybird/releases/tag/2026.52.1)). Its site says it ["isn't ready to replace your everyday browser yet"](https://ladybird.org/), and the team makes ["no promises about security today"](https://ladybird.org/posts/alpha). Service workers are hidden because they cannot run yet. In the first eight days users sent 2,315 broken-site and 1,447 crash reports ([November news](https://ladybird.org/newsletter/2026-11-30)). It is moving fast: passkeys, WebRTC and extensions exist. It is a whole browser; whether it has a supported embedding API: unverified.

## 5. Swift or Rust for the shell

| | Swift | Rust with objc2 |
|---|---|---|
| Memory | Same (your measurement) | Same |
| WebKit coverage | All of the SDK on day one | Good but late. The published `objc2-web-kit` is 0.3.2 from 4 October 2025 ([crates.io](https://crates.io/crates/objc2-web-kit)). It has the extension classes, `interactionState` and session storage ([docs.rs](https://docs.rs/objc2-web-kit/latest/objc2_web_kit/)), but the macOS 27 geolocation and form-submit delegate methods are missing from its delegate pages |
| macOS 27 bindings | n/a | Only on the main branch, generated from Xcode 27.2 ([lib.rs](https://github.com/madsmtm/objc2/blob/7ae07cf7fd238026137ace8e62f94a43cab4870a/crates/objc2/src/lib.rs#L66-L80)). A release request is [open](https://github.com/madsmtm/objc2/issues/892); the maintainer said in November a new job takes his time |
| Async delegates | Completion handlers map to `async` (SDK `WK_SWIFT_ASYNC` marks) | Blocks and hand-written delegate classes. `async` support has been [an open issue since 2022](https://github.com/madsmtm/objc2/issues/279) |
| Liquid Glass | AppKit and SwiftUI | AppKit's `NSGlassEffectView` is bound ([docs.rs](https://docs.rs/objc2-app-kit/latest/objc2_app_kit/struct.NSGlassEffectView.html)). SwiftUI is a Swift API, so it needs a Swift helper (inference; its SDK headers are only two stubs) |
| Memory safety | Safe Swift | Safe Rust, but calls into Apple's frameworks are the unsafe part. A real use-after-free on macOS 13-26 hit a Tauri app through ordinary code, fixed in objc2 0.6.5 ([issue 861](https://github.com/madsmtm/objc2/issues/861), [changelog](https://github.com/madsmtm/objc2/blob/7ae07cf7fd238026137ace8e62f94a43cab4870a/crates/objc2/CHANGELOG.md)) |
| Signing | Xcode handles profiles and entitlements | Same `codesign` underneath, but we write the bundling and profile steps (inference). Swift without Xcode's automation has the same work, see [TASK-313](https://github.com/tienshiao/detour/blob/1a13d7c9892308f62977de3a5395bf2700506f67/backlog/tasks/task-313%20-%20WebAuthn-security-keys-and-passkeys-dont-prompt-in-Detour-%E2%80%94-find-the-gate-likely-the-web-browser-public-key-credential-entitlement-and-enable-them.md) |
| People and examples | In the notes on 157 browsers, 34 of the 42 WebKit-only ones are Swift and 2 use Rust with a web interface (secondary: byearc notes, my count). Search alone is about 169,000 lines of Swift under MIT ([README](https://github.com/driceroland/Search/blob/92ae8dfb771c00b4b7eb3764d0001888b1a53f38/README.md)) | Rust appears mostly in Chromium-based ones in the same notes. No hiring data was collected: unverified |

objc2's own README says Swift was "built from the beginning for Objective-C interop" and that objc2 "will probably never reach" parity ([README](https://github.com/madsmtm/objc2/blob/7ae07cf7fd238026137ace8e62f94a43cab4870a/README.md)).

### Recommendation

**Swift + AppKit on system WebKit, macOS 27 minimum, Developer ID distribution.** Keep pages behind one small internal protocol, so a second engine stays possible, but do not build one. If you want Rust, use it later for a pure library with no Apple calls (filter-list compiler, import, sync), not for the shell.

### Strongest argument against it

**Against WebKit:** we would build on an engine we can neither fix nor patch, controlled by the maker of a competing browser. Tab mute, Picture in Picture and the inspector need private calls, web push is closed, and Chrome extensions need a compatibility layer that never ends. Chromium gives all of these, and most people leaving Arc or Dia come from Chromium. If extensions "just working" matters more than weight, this choice is wrong.
My answer: the brief is the lightest browser, and an engine that adds over 100 MB to the download and at least a weekly release breaks that promise on day one.

**Against Swift:** it ties the product to Apple. Rust would keep a Windows or Linux version possible and make the core logic portable. My answer: with WKWebView the engine is already Apple-only, and the shell is mostly Apple calls, so little code would carry over (inference).

## What could sink the project

1. **Passkeys refused or slow**, if there is no organization account. People cannot sign in with iCloud passkeys or security keys.
2. **The GPU surface leak** in long sessions, if it still exists in current WebKit.
3. **Extensions**: password managers need shims for WebKit bugs.
4. **No web push**, which makes sleeping mail and chat tabs silent.
5. **A macOS update breaking private calls.**
6. **Unpatched engine on macOS 26**, if the inference in section 3 is right.

## Check next, on this Mac, after the memory benchmark

1. Sleep and wake 20 real sites with `interactionState` plus public session storage. Record what is lost and how much memory returns per process.
2. Switch tabs for 48 hours and count the GPU process's surfaces with `vmmap --summary`.
3. On a macOS 26 machine with Safari 27.3, compare the WebKit version a WKWebView app loads with Safari's.
4. Confirm the developer account type, then prepare the entitlement request.
5. Play Netflix in a plain WKWebView app on system WebKit.
