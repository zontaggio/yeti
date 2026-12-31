# Yeti: the research on one page
*YET another Internet browser. 30 December 2026.*

**Conclusion:** cloning Arc sets nobody apart, and the language does not decide the weight. The open space is the feel of Arc with little memory, few parts and a character who does something. That is Yeti: the system WebKit, a native Swift shell, and tabs that sleep without losing their place.

## What was read
- The entries of all **157** Arc replacements listed by [byearc](https://byearc.com/), one by one.
- Engine and platform, from primary sources: [engine.md](research/engine.md).
- What people loved and used in Arc and Dia: [ux.md](research/ux.md).
- How agents use browsers, and what goes wrong: [agents.md](research/agents.md).
- Measurements made on this machine: [bench.md](research/bench.md).

## What changed our minds
1. **The Arc checklist is saturated.** Of the 155 active ones, 142 have a sidebar, 134 have Spaces, 124 have Peek and 114 import from Arc.
2. **Arc itself says few people used it.** ["Only 5.52% of DAUs use more than one Space regularly"](https://browsercompany.substack.com/p/letter-to-arc-members-2025); Live Folders, 4.17%. Yet Spaces are what fans miss most. Both can be true, so Spaces come later and stay out of sight until there is a second one.
3. **Rust, Go and Swift weigh the same** on top of WebKit: 58, 59 and 58 MB with the same blank page. Swift wins by having every Apple API on day one.
4. **The weight is the pages.** Six real sites awake: about 1 GB. The same six with five asleep: 164 MB. No shell optimization comes close.
5. **WebKit alone does not make a browser light.** Some Chromium browsers claim less memory than WebKit ones in their makers' own tests. The sleep policy is what does it.
6. **Bloat arrives as switches that are "off by default".** Search went from about 7 to 19 MB that way. Our rule: one setting in, one setting out.

## What we took, and from whom
| Idea | Seen in | In Yeti |
|---|---|---|
| Nothing runs until it is needed | Search, Feather | yes |
| Sleep without losing anything, and say why a tab stayed awake | Quo, Lun, Zigzag | yes |
| The tab row is the address bar | Oriel | yes |
| One box for everything | Flight | yes |
| A button appears only when it is useful | Mine | yes |
| Old tabs rest in sight, nothing closes by itself | Mine, Firn | yes, "on ice" |
| Going back past the beginning returns to the opener | Halo, Ody | yes |
| Links are cleaned on click | Cam, Tern | yes, known trackers only |
| The window takes the page's color | Pharos, Aster | yes, quietly |
| A list that draws only what is in sight | Lun, Zigzag | yes |
| Back to the **same sentence**, even in a window of another size | our own | yes, **our bet**: Quo, Lun and Search keep the position, not the paragraph |
| Spaces as whole identities | Firn, Swell | later |
| One small window to peek at links | Callisto | later |
| A weight budget that breaks the build | Zigzag | later |

Ideas, not code: nothing was copied from these projects.

## What we turned down
An AI of our own (yours can come in, see [agents.md](research/agents.md)), accounts, telemetry, notes, easels, a terminal, live folders, a theme editor, a store of our own, two engines.

## Name and mascot
- None of the 157 is called **Yeti**. The closest is **Yab** ("Yet Another Browser"), which weakens the joke a little, not the name.
- YETI is a registered trademark for other software ([YETI Software Inc.](https://trademarks.justia.com/883/78/yeti-88378297.html), classes 9 and 42), and YETI Coolers often contests marks. Fine for personal use and open source. **Talk to a trademark lawyer before selling it.**
- The yeti is an original drawing: a horned head with a screen for a face, drawn in code from a single shape.

## Limits
Competitors' numbers are their makers' claims. The list changes every day. There is no first-hand Reddit after 13 October 2026. Energy use and sessions of several days were not measured.
