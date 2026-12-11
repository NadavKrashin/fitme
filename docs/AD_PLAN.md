# Ad plan: FitForMe on Instagram

Nadav asked (2026-12-10) for an ad for Instagram: "snappy, trendy, motion graphics", planned with Codex. This is
the plan. **A first cut is built** (2026-12-10, "Lets go"): the code is in [`marketing/ad/`](../marketing/ad/)
and its README has the commands. Three videos come out: the 15-second ad with each opening, and a 6-second cut.
Two things in it are stand-ins: the music (a beat made in code) and the App Store badge (plain words, with room
left for Apple's artwork). The timings below are the built ones.

## What the ad has to do

- **Goal:** first users. People see it in Reels, tap, and download the free app.
- **One idea:** the outfit is already in your closet. Everything in the ad serves that sentence, and the first
  frame says in plain words what the app is.
- **Who:** 18 to 34, into outfits, capsule wardrobes and getting dressed faster. English. Only countries where the
  app is on sale (no EU country until the trader status is declared).

## What Codex changed

The first draft opened on "Nothing to wear?" and ran seven beats: the studio photo, a closet grid with a counter,
an outfit, two swaps, a Lisbon bag, three app screens and an end card. Codex's objections, checked and accepted:

- It took five seconds to show why anyone should install, and the opening made the app look like a photo editor.
- Seven beats in 15 seconds leaves nothing readable. One proof per beat, and hold it.
- A "63 pieces" counter makes setup look like homework.
- "19 pieces → 114 outfits" belongs in a travel ad of its own, not as a detour here.
- Clothing that moves at 12 steps a second lands unevenly in a 30 fps video; use 15 (each pose held two frames).

Not taken: Codex's cut holds one app screen for four seconds. That isn't the snappy ad Nadav asked for, so the
screens stay but move (a push-in, a hand-drawn circle, pieces landing on the beat).

It also found two stale lines in the store listing's screenshot notes (15 pieces and 50 pieces, 753 looks; the
screenshots show 19 and 63 pieces, 849 looks). Fixed.

## The ad: 15 seconds, 9:16

Music at 120 beats a minute, so a beat every half second; every cut and every word lands on one.

| Time | What you see | Words on screen |
|---|---|---|
| 0 to 3 s | Cream paper. A plain drawn phone showing the app's Closet, with a tee, a denim jacket, jeans and sneakers lying around it. The pieces go into the phone one by one and its screen shows the outfit made of them. The words are there from the first frame. | **The app that picks outfits from your own clothes.** |
| 3 to 6.5 s | Butter paper. The same phone on the closet's grid. A photo print of the denim jacket on a bed lands, becomes the clean studio photo, and drops onto its place in the grid. | **1. Photograph your clothes.** Three pieces are enough to start. |
| 6.5 to 11 s | Sage paper. The phone on the Today screen: a hand-drawn loop lands on the weather (19°, 10% rain), then the screen scrolls to today's outfit. | **2. Get an outfit every day.** Picked for today's weather. |
| 11 to 15 s | Cream paper. The end card, held: the icon, the name, the line, the store line; the outfit's pieces along the bottom. | **FitForMe** · Outfits from clothes you own · Free on the App Store |

- **Why this story (2026-12-11):** the first cut opened on "You already own this outfit." and Nadav said of it:
  "If I were to watch this for the first time having never seen this app I would not know what this app does."
  A cold read by Codex agreed (a half-attentive viewer took it for a photo cut-out app). So the first frame now
  says what the app is, a phone makes it read as an app, and the rest is two numbered steps. The swap is out of
  this cut; its captures are kept for a later one.
- Opening B: "Nothing to wear? This app dresses you from your closet."
- The phone is a plain outline drawn by us, flat and without an iPhone's details (Apple's rules bar drawn or
  tilted iPhones). Each cut is a quick paper wipe to the next color, and every landing falls on the beat.

- **Caption (44 characters at most in Reels):** "Outfits from the clothes you already own."
- **Small print on screen** during the app beats: "Sequences shortened." On the end card: Apple's trademark credit.

### Versions

- **Two openings to test,** same picture and edit: "The app that picks outfits from your own clothes." and
  "Nothing to wear? This app dresses you from your closet."
- **A 6-second cut for Stories:** the opening and the end card.
- **Later, a second ad for travel:** "5 days in Lisbon. 19 pieces. Every day dressed." It is a different promise
  and gets its own 15 seconds.
- **Men's and women's:** the demo closet is mostly menswear. A women's version needs women's pieces and screens;
  Nadav decides whether to make one first, the other, or both.

## The look

- **The app's own colors:** cream paper `#F6F1E9`, ink `#2C2C2A`, terracotta `#B4532A`, sage `#E3E8DA`, butter
  `#F3E3C3`.
- **Paper cut-out collage:** clothing cut-outs with a soft shadow that move in steps (15 poses a second) like stop
  motion; big serif words that land on the beat; terracotta marks drawn by hand.
- **Type:** Newsreader (open licence) for the big words, a plain sans for small print. The app's own serif is
  Apple's New York, which Apple licenses for app screens, not for ad headlines; it appears only inside real
  screen captures.
- **Pictures:** the demo closet's product images (`FitMe/DemoData/Images`, generated, ours), the jacket-on-a-bed
  pair from the app's first-photos example, and real captures of the app running on demo data.

## Rules the ad keeps

- **Instagram (Meta's ads guide, read 2026-12-10):**
  - 9:16, MP4, H.264 with AAC stereo sound, a steady 30 frames a second, no edit lists in the file.
  - Under 16 seconds, so Stories plays it whole.
  - Nothing that matters in the top 14%, the bottom 35% or the outer 6% of each side: Instagram's own buttons
    cover those.
  - Works with the sound off: every message is on screen.
  - No licensed or trending songs in ads: a track from Meta's Sound Collection, or one with paid-ad rights.
- **Apple's marketing guidelines:**
  - One App Store badge, Apple's own artwork, still (not animated or tilted), at least 40 px high with clear space.
  - No drawn or 3D iPhone. The app's screens are shown as flat captures without a device.
  - Real captures of the app, made-up data only (the demo closet), no iPhone system sounds.
  - "Sequences shortened" where the app is sped up; Apple's trademark credit with the badge.
- **True to the app:** every number and screen comes from the app running on the demo closet. The studio photo is
  shown as a cut, not as instant; the small print says so.
- **No tracking:** the app has no ad or analytics SDK and the ad doesn't add one.

## How it gets made

- **In code, on this Mac, at no cost:** a small web animation (one timeline, 450 frames) rendered frame by frame
  in a headless browser and encoded with ffmpeg. The two openings and the 6-second cut come from the same
  timeline.
- **Not AI-generated video:** it would drift from the real product, and it costs credits.
- **Where:** its own folder (`marketing/ad/`), outside the app. Fonts' licences, where each picture came from and
  the music's rights are kept with it.
- **Checks before it runs:** watch it muted, check every word can be read in its time, check it on an iPhone in
  Reels and in Stories with Instagram's buttons over it, and check the file has no edit lists.

## Running it and reading the result

- **Campaign type:** traffic to the App Store page. Without an SDK Meta can't count installs, so it optimises for
  taps on the link.
- **Counting downloads:** an App Store Connect campaign link per opening (same `pt`, a different `ct`). Apple
  shows first-time downloads per link in App Analytics, once a link has at least five; it credits a download to
  the last link tapped in the 24 hours before.
- **What to look at:** in Meta, the share of viewers who tap through, the cost per tap, and how long people
  watch. In Apple, first-time downloads per opening and what each cost.
- **Start small:** two openings, the same audience, budget and placement, for a week. A week is a first look; if
  too few people download to compare, the taps are the result and the download question stays open.
- **Before spending:** check the link opens the store page from Instagram on an iPhone, and that the app is free
  and on sale in each country targeted.

## Nadav decides

- Build the first cut?
- Men's closet, women's, or both.
- The music: he picks a track from Meta's Sound Collection, or the first cut uses a plain royalty-free beat.
- Budget and countries, when it is time to run it.
