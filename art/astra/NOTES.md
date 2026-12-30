# The one who saves your place

This is the third of [five studies](preview/studies.svg). The stretched foot and the heavy arm say "leave it with me" before he opens his mouth. The uneven horns and the wind-blown tuft still read when only the [silhouette](preview/silhouette.png) is left.

The outline is petrol `#102C32`. The snow fur `#FFFCED` takes the shadow `#A0CFC8` by day and `#79B5B2` by night. The ice runs from `#C0FFEF` to `#1A999C`, with `#64E2DF` in front. The amber `#FFB52C` ties the eyes and horns to the spark that travels with a tab.

| Gesture | Length | What he does |
| --- | ---: | --- |
| [hello](preview/hello.mp4) | 850 ms | Sees you, lifts his chin and taps his foot. |
| [keep](preview/keep.mp4) | 965 ms | Follows the spark and steadies the ice with his hand. |
| [wake](preview/wake.mp4) | 1,090 ms | The block jumps and his eyes follow the spark. |
| [notFound](preview/notFound.mp4) | 1,140 ms | Looks both ways and blinks. |

Use `YetiView(frame:)` at 220 pt and call `play(.hello)` when it opens. Every gesture can be interrupted and ends in the resting pose. With Reduce Motion on, the pose appears at once. In the sidebar, draw `YetiView.mark` at 16, 24 or 32 pt with `respectFlipped: true`.

[Both appearances](preview/contact.png) · [Icon sizes](preview/icon-sizes.png). To export again, run `sh art/astra/preview/render.sh` on macOS with Swift and ffmpeg, and Reduce Motion off. The app itself needs only the Swift file and the ICNS.
