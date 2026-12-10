# FitForMe Instagram ad

A 15-second vertical (9:16) ad for Instagram Reels and Stories, made in code from one timeline, with two
openings to test and a 6-second cut for Stories. The plan behind it is [docs/AD_PLAN.md](../../docs/AD_PLAN.md).

`index.html` is the whole ad: `renderFrame(frame, variant)` sets every element from the frame number alone (no
timers, CSS animation or unseeded randomness), so a frame always gives the same picture. A headless Chrome steps
through it and ffmpeg encodes the frames.

## Commands

Needs Node 22.12 or newer, ffmpeg and Google Chrome at `/Applications/Google Chrome.app` (set `CHROME_PATH` for
another place). `npm install` fetches the three packages in `package.json` and puppeteer-core's own dependencies
(pinned in `package-lock.json`); no browser is downloaded.

```bash
cd marketing/ad
npm install       # puppeteer-core and the two fonts
npm run audio     # out/track.wav (15 s) and out/track-6s.wav (6 s)
npm run render    # frames, the three videos and the contact sheets (about 2.5 minutes)
npm run check     # the files' format, timing and decoding, no edit lists, and the safe area on every frame
```

`SCALE=1.3333333 npm run render` renders the same layout at 1440x2560 (then run the check with the same
`SCALE`).

What comes out, in `out/` (ignored by git):

| File | What |
|---|---|
| `fitforme-ad-a.mp4` | 15 s, opening A: "You already own this outfit." |
| `fitforme-ad-b.mp4` | 15 s, opening B: "Same closet. New outfit." (only frames 0-65 differ: the opening and the wipe out of it) |
| `fitforme-ad-6s.mp4` | 6 s for Stories: opening A held to 2.5 s, then the end card (its store line is up for the last 2.5 s) |
| `sheet-a.jpg` | opening A, one frame every half second, for review |
| `sheet-b.jpg` | opening B's first 2 s, one frame every 5 |

The videos are H.264 (High, level 4.2 at 1080x1920, 5.1 at 1440x2560; yuv420p, 30 fps constant) with AAC stereo
at 48 kHz, 192 kb/s, the index at the front (`+faststart`) and no edit list, which Meta rejects. The check proves
these from the files, along with exact durations, frame times on a 1/30 s grid from 0, and a clean decode of both
streams. Without an edit list, the AAC encoder's 1024-sample priming plays, so the sound runs about 21 ms behind
the picture; that is too little to notice, and is left as it is.

Instagram's buttons cover the top 14%, the bottom 35% and 6% at each side. On every frame of all three videos the
check measures the elements marked in `index.html`: the ad's own words, the logo, and a box over the point of each
app beat (the weather card, the Swap button, the rust polo, the top's place in the collage) once its card has
settled. They must lie inside the safe area, no two lines of words may overlap, and no picture may cover a word.
It does not look at text inside the app captures. It first proves it can fail, on three planted mistakes.

## Where everything comes from

| What | Source | Rights |
|---|---|---|
| App screens | `assets/captures/*.png`: real captures of the app on its demo data | ours |
| Clothing cut-outs | `FitMe/DemoData/Images/demo-*.png` (used in place) | ours: generated product photos, cut out by the app; see "Demo closet is menswear with AI-generated product photos" (2026-11-06) in `docs/DECISIONS.md` |
| Jacket on the bed, its studio photo | `FitMe/Resources/Assets.xcassets/Example*.imageset` (used in place) | ours: the app's first-photos example; `docs/HANDOFF.md` notes the jacket photo is generated and the studio photo is the app's own result |
| Logo | `FitMe/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png`, the same artwork as `Logo.imageset` at a size that stays sharp | ours |
| Newsreader (headlines) | npm `@fontsource-variable/newsreader`, loaded from `node_modules` | SIL Open Font License 1.1 |
| Inter (small print) | npm `@fontsource-variable/inter`, loaded from `node_modules` | SIL Open Font License 1.1 |
| Music and sounds | made in code by `audio.js`: an original 120 BPM groove, paper "thwips" and an end hit | ours |
| puppeteer-core | npm, drives the installed Chrome | Apache 2.0 |

## Still a stand-in

- **The music.** `audio.js` makes a plain original beat so the cut has sound. The real ad needs a track from
  Meta's Sound Collection or one with paid-ad rights (see the plan).
- **The App Store badge.** The end card says "Free on the App Store" in plain text and leaves about 300x100 px
  free under it (y 1020 to 1120) for Apple's own badge artwork, which is added later, still and untilted.
