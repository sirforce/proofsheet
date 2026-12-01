# Proofsheet 1.3 launch video

The video described in [`SCRIPT.md`](SCRIPT.md), rendered from the app's real screenshots by
[`render.swift`](render.swift). Every frame of the app is a screenshot from `docs/images/` (plus
`assets/test-cases-dark.png`, the snapshot-test grid). The renderer only crops, pushes in and cuts
them, and draws the script's on-screen text, highlights and burned-in captions. It draws no app UI.

## What the renderer makes (in `output/`, not committed)

| File | What it is |
| --- | --- |
| `proofsheet-1.3-launch-50s-16x9.mp4` | Main cut, 1920×1080, for the Proofsheet page, LinkedIn and X |
| `proofsheet-1.3-launch-50s-9x16.mp4` | Main cut, 1080×1920, for vertical feeds |
| `proofsheet-1.3-launch-15s-16x9.mp4` | 15-second cut (shots 1, 3, 4, 7 and 10), 1920×1080 |
| `proofsheet-1.3-launch-15s-9x16.mp4` | 15-second cut, 1080×1920 |
| `proofsheet-1.3-launch-50s.srt`, `…-15s.srt` | The captions as subtitle files, for platforms that take captions separately |
| `VOICEOVER.md` | The narration with the second each line starts, for recording the voiceover |

All are H.264, 30 fps, with no sound: the voiceover is recorded separately and laid on top.
None of `output/` is committed; the videos are large (about 100 MB together) and everything rebuilds in about a minute:

```sh
swiftc -O marketing/launch-video/render.swift -o build/render-launch-video
build/render-launch-video . marketing/launch-video/output                 # all four videos, SRTs, VOICEOVER.md
build/render-launch-video . marketing/launch-video/output --no-captions   # the same without burned-in captions
build/render-launch-video . /tmp/stills --stills 17 32.5 47.5             # PNG stills at those seconds (add 100 for the 15 s cut)
```

## Changes from the script

- **50 seconds, not 40.** At 40 seconds several lines couldn't be spoken in their shots. For example,
  "737 test documents checked against GitHub. 733 match. The other four are written down." takes
  about 8 seconds aloud, and the script gave it 4. Every shot now has room for its line, and the
  page still appears at 0:07, so the opening is as fast as before. The 15-second cut is exactly 15 seconds.
- **The Word joke has a beat.** PDF, HTML and EPUB drop in while "And when someone asks for a Word
  document," is spoken. The Word label lands alone at 0:27.6, on "you can stay calm."
- **Shot 5 highlights "rendered"** in the source, then the same word on the page a second later.
  The screenshot can't show a word changing, and drawing a change would be drawing the app.
- **Vertical framing.** The 9:16 versions crop each screenshot to its important part (the table,
  the diagram, the search pane) and pan where the script says to drift. Compare instead shows the
  whole window and pushes in, so both sides of the change stay in frame.
- **Not made:** the optional "This part was televised" last beat, which needs the article to be
  published first.

## Recording the voiceover

Read the lines in `output/VOICEOVER.md` (made by the renderer), starting each on its time. The burned-in captions show the same
timing on screen, so you can also just read along with a video. Record one real Space key press for
0:07.0 in the main cut and 0:04.0 in the short cut. If a line runs long, the timing table in
`render.swift` (`mainCut` / `shortCut`) moves the shots and captions together.
