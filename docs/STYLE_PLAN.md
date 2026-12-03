# Your style: plan

Status: **version 1 is built (2026-12-03)**; what's verified and what isn't is in [HANDOFF.md](HANDOFF.md). Nadav
asked for a way to see and personalize what FitMe thinks he likes, then left it to be finished while he was offline,
so the open choices below were made with Codex and are his to revisit.

## Why

- **Learning is slow and silent.** A new user gets generic suggestions for the first week, which is when they decide
  whether to keep the app. They can't say "I never wear yellow".
- **What was learned can't be corrected.** Insights showed "You skip: beige with grey", which may come from one
  outfit hidden for another reason. The only fix was "Forget what FitMe learned", which drops everything.
- **Hidden outfits were gone for good.** An outfit hidden with ✕ is never suggested again, and there was no list of
  them and no way back after the Undo toast.

## What the user gets

A **Your style** screen, opened from Settings and from Insights (where it replaces the "Your taste" card with a
summary and a link). _Since 2026-12-04 it opens from Settings only, and its first part looks different; see "The
editor, redone" at the end._ Three parts:

1. **What you told FitMe.** Set by hand, changeable any time:
   - **Colors:** every color family as a swatch chip with three states: love, no opinion (the default), avoid.
     Each chip shows how many pieces in the closet it applies to, because the families are the app's own ("beige"
     chinos can measure as khaki).
   - **Styles:** up to three of minimal, classic, street, sporty, preppy, edgy, boho, romantic, outdoor.
2. **What FitMe learned.** From ♥, ✕ and "Wear this":
   - Each color pairing it ranks higher or lower, with a **Remove**, and up to two of your saved or worn outfits in
     those colors. They are labelled as outfits *with these colors*, not as where the pairing came from: the
     learning is a faded sum of many reactions and can't be traced to one.
   - "Forget what FitMe learned" stays, at the bottom, and says what it keeps.
3. **Hidden outfits.** Every outfit hidden with ✕ whose pieces are all still in the closet, as a small flat-lay,
   each with **Bring back**.

A new user is asked for their colors and styles in onboarding, in a step before the first photos that can be
skipped. (Version 1 asked with a card on Today instead; Nadav chose the onboarding step on 2026-12-03 and the card
was removed. Someone who finished onboarding before this isn't asked again; the screen is in Settings.)

## Decisions

1. **What you say changes the order, not the grade and not what's allowed.** Stated taste moves an outfit up or down
   the ranking (`ScoreBreakdown.ranked`) by up to `statedPoints` (6). It never changes `total`, so "Great match"
   means what it meant, and a trip's requirement of a good-enough outfit (`PackingOptions.scoreThreshold`) admits
   the same outfits. "Avoid beige" can therefore never leave a day undressed; it makes other outfits come first.
   - A trip also *finds* the same outfits whatever was stated: its search keeps the partial outfits it would keep
     with nothing stated, and taste only orders what it found.
   - Taste still chooses among those outfits, and so among pieces, which can use up a limit another day needed (a
     pair of shoes taken for its color where the trainers had to go). So when a bag packed with taste leaves a day
     undressed, FitMe also packs it with nothing stated and keeps that bag if it dresses more days.
   - Today's search is steered by taste, so outfits in loved colors are found in a closet too big to try in full.
     When that finds fewer than it needs, the search made without taste fills in.
   - On a day too cold for the closet, taste is set aside: the warmest outfits come first, exactly as with nothing
     stated. Taste must not pick a colder outfit for its color.
2. **Stated and learned are kept apart.** What the user said is not overwritten by what was learned, survives
   "Forget what FitMe learned", and is shown separately.
3. **What you said outranks what was inferred, in the order.** A color you avoid gets no credit there from a
   learned liking of a pairing that includes it. A learned dislike still counts, and so does what was learned about
   exact pieces. The match itself (`total`) is judged as before, by decision 1.
4. **No preferences, no change.** With nothing set, every score and the order are exactly what they were.
5. **The color mood on Today (Neutral, Mixed, Colorful) stays.** It's about today; this is about always.
6. **Bringing an outfit back restores it and clears the dislike of its own pairs of pieces.** The ✕ can't be undone
   exactly (its nudge has faded and mixed with other reactions), but left in place it kept the outfit off the list
   it was just brought back to, which a test caught. The pairs go back to "no opinion", and stay there if an older
   reaction to one of them is taken back later (un-saving an outfit that shares the pair). What was learned about
   the colors is left to fade.
7. **Forgetting sticks.** After removing a pairing, or forgetting everything, taking back an *older* reaction
   (un-saving an old ♥, removing an old wear) leaves it removed. Before this, that would have taught FitMe the
   opposite.

## Engine

- **`StylePreferences`** (`Codable`), held in `StyleProfile.preferences`: `lovedColors`, `avoidedColors`
  (`Set<ColorFamily>`) and `styles` (`Set<StyleTag>`). Like `temperatureFeel` it is the user's own: it survives
  `forgetLearned(asOf:)` and doesn't count toward `isEmpty`.
- **Ranking:** `ScoreBreakdown.preference` is 0...1 with 0.5 neutral; `ranked = total + (2 × preference − 1) ×
  statedPoints`, less any learned liking of a color the user avoids (`affinityScore(heedingAvoidedColors:)`).
  Outfits are ordered by `ScoredOutfit.rankScore` everywhere they are ordered (suggestions, variety, swaps,
  packing's choice among eligible outfits); `score` is still what ratings and thresholds read.
- **Search:** `OutfitGenerator.build(tasteGuidesSearch:)`. Off (packing, the closet analysis), the beam is cut as if
  nothing were stated (`OutfitContext.withoutStatedTaste`); on (`suggest`), taste chooses which partial outfits
  survive, and the taste-free search is merged in when that finds fewer than the limit. The warmest fallback for a
  day too cold for the closet is searched and ordered without taste.
- **Packing:** `PackingOptimizer.pack` packs again with nothing stated when the first bag leaves a day uncovered,
  and returns whichever covers more.
- **Shares:** each part has its own, so choosing styles doesn't weaken colors:
  - **Color (0.7).** By each piece's main color, clothes and shoes. Loved colors count by how much of the outfit
    they are, weighted by how much a piece shows (top, one-piece, coat 1; trousers 0.8; a layer 0.7; shoes 0.4),
    up to half the share. An avoided color costs by its most visible piece and isn't diluted by the rest: an
    avoided shirt costs the whole share, under a coat or not.
  - **Style (0.3).** The share of the tagged pieces that carry a chosen style. Other styles take nothing away.
- **Corrections** (`StyleProfile+Corrections.swift`): `forget(_:asOf:)` removes one color pairing and remembers when
  (`colorPairingsForgottenAt`); `forgetLearned(asOf:)` remembers when everything was forgotten (`forgottenBefore`);
  `bringBack(hiddenAs:asOf:)` goes by the id the outfit was hidden under (which lists its pieces as they were) and
  remembers when it cleared each pair of pieces (`pairsForgottenAt`); `revert` skips what was forgotten or cleared
  after the reaction was logged; `shows(_:in:)` says whether an outfit wears a pairing's two colors, by the rule
  the learning uses. Each correction sets `correctedAt`; reactions and their undo don't.
- **`StylePreferences` keeps its own limits** however it is made (chips, initializer, decoding): a color is loved or
  avoided, never both, and at most three styles.
- The closet analysis ignores taste, as before: Insights measures what the closet can make, so a suggested buy can
  be in a color you avoid.

## App

- **`Features/Style/`:** `StyleView`, `StylePreferencesEditor`, and `StyleSummary` (the pure parts: counts per color,
  outfits with a pairing's colors, hidden outfits that can still be made, the one-line summary).
- **`FeedbackRecorder`:** `setPreferences`, `forget(_:)`, `bringBack(_:)`.
- **Insights:** "Your taste" is a summary and a link (removed 2026-12-04). **Settings:** a "Your style" row, which
  now carries that summary.
- **Today:** refreshes when preferences change or the user corrects what was learned (`TodayRefreshKey` holds
  `correctedAt`), and not on a ♥, a ✕ or the Undo of one. After a correction it stops hiding outfits the profile no
  longer rejects. A search that finishes after a newer one started is dropped, and so is a stylist answer from
  before a refresh. The ✕ toast's Undo undoes that hide only: after a correction it does nothing, and tapped while
  a search is under way it searches again, since the result on its way still has the outfit hidden.
- **Onboarding:** a `style` step between the weather and the first photos, with the same editor as Your style;
  each tap is saved as it's made. The step reached is stored, so a first run closed part way goes on from there
  instead of being taken for an install from before onboarding existed.
- A profile that fails to decode is logged before the empty one is used.

## Stored data

- `StyleProfile` is stored as JSON. `preferences`, `forgottenBefore`, `colorPairingsForgottenAt`,
  `pairsForgottenAt` and `correctedAt` are added with `decodeIfPresent` and defaults, with a test that decodes a
  profile saved before them.
- Nothing else changes; saved outfits, wear history and hidden outfit IDs are read as they are.

## Not in this version, and why

- **Fit ("fitted or relaxed").** Most pieces are tagged "regular" (it is the default when the tagger or the user
  says nothing), so the setting would change nothing visible. It needs fit to be tagged reliably first. That part
  is done (2026-12-03, Nadav's answer to question 2): the tagger's rubric says what each fit looks like in a photo,
  and the item editor shows Fit as four buttons with a line on what it's for. Pieces already in a closet keep the
  fit they have until they're edited, so the setting itself still waits.
- **Telling the stylist.** Claude already picks among outfits ranked with the preferences. Sending stated taste to
  it would also need the consent text to say so.
- A per-piece "never suggest" or "favorite"; preferences per occasion; how dressy you like to be; editing the
  opinion about one pair of pieces; extras and secondary colors in the color rule.

## From Codex's review of the plan (2026-12-03)

Adopted: ranking separate from the score that grades and thresholds read; a fixed share per part, with missing
evidence neutral; an avoided color counted by its most visible piece; stated avoidance over a learned liking;
forgetting that later undo respects (this also fixes the same fault after "Forget what FitMe learned"); bring back
as eligibility only; honest labels for the example outfits; piece counts on the color chips; fit, the onboarding
step and the stylist line deferred; the reset confirmation says what it keeps.

Not adopted: dropping styles along with fit (style tags are set by the tagger on most pieces and untagged pieces
are neutral, so the control does something and can't hurt).

## From Codex's review of the code (2026-12-03)

Eleven findings, all confirmed against the code and fixed, each with a test that failed first:

1. Avoiding a color FitMe had learned you like lowered the outfit's match score, not only its place. The score now
   ignores it; the order heeds it.
2. A trip's search was steered by taste, so a narrow search could lose the only outfit good enough for a day. It
   now finds the same outfits whatever was stated (decision 1).
3. An outfit hidden while Today's suggestions were loading came back when they arrived.
4. An older search for suggestions, or a stylist answer, that arrived late replaced newer results.
5. Undo on the "Hidden" toast, tapped after the outfit was brought back, added it twice and taught a liking.
6. Un-saving an outfit after a bring back that cleared one of its pairs brought the dislike back.
7. An Undo from before "Forget what FitMe learned" could unhide an outfit hidden again since.
8. Removing a pairing, or forgetting with nothing hidden, didn't refresh Today.
9. A hidden outfit whose piece changed category couldn't be brought back (its id had changed).
10. Preferences built or decoded whole could hold a color as both loved and avoided, or four styles.
11. The screen looked each photo up by scanning the whole closet.

A second pass on those fixes found seven more, also all confirmed and fixed:

1. Taste could still cost a trip a day through the pieces it chose (found on a casual, work and sport trip with
   room for two pairs of shoes). The bag packed with nothing stated now stands when it dresses more days.
2. The Undo of an ordinary ✕ re-ran Today's suggestions and dropped the stylist's picks, because any fall in the
   number of hidden outfits counted as a bring back. Corrections are now dated (`correctedAt`) and only they
   refresh.
3. An old Undo could undo a newer hide of the same outfit.
4. Bringing back an outfit with a re-filed piece left the dislike of that piece's pairs in place.
5. On a day too cold for the closet, a taste could give colder or fewer outfits than no taste.
6. A style that isn't a choice (swimwear) could be toggled on and then lost on save.
7. The test for overlapping searches depended on timing.

A third pass found three, fixed the same way:

1. Undo tapped while Today was searching again (after a change of occasion or color mood) restored the outfit, and
   the search's result then removed it. This one is older than Your style.
2. On a day too cold for the closet, taste could still put a slightly colder outfit first. Taste is now set aside
   on such a day.
3. The test for overlapping searches could pass without having seen the race. It now repeats until it has.

A fourth and last pass found two, fixed the same way:

1. After that Undo, the search already under way could still arrive and be shown for a moment before the new one.
   It is now counted out at the moment of the Undo.
2. The test for overlapping searches still left the order they finish in to the scheduler. `TodayModel` now takes
   its search as a parameter (`TodayModel.Search`), and the tests hold searches at a gate (`GatedSearch` in
   `Fakes.swift`) and release them in the order the race needs.

These last two fixes were not sent back to Codex.

## Nadav's answers (2026-12-03)

1. **How strongly "avoid" counts.** First asked as "6 points", which he couldn't answer. Asked again as what he'd
   see, he said: an outfit with an avoided color can still show near the top if the other things in it are what
   the person likes. That is how it works: an avoided piece costs the outfit its place, loved colors and chosen
   styles in the rest of it win some of that back, and what was learned about its exact pieces still counts. No
   change; `anOutfitWithAnAvoidedColorCanStillRankWellWhenTheRestIsLiked` holds it in place.
2. **Fit:** yes, the tagger and the item editor should push for a real fit. Done (see "Not in this version"). Then:
   build the preference "so I can set it and see that it works", plan first. The plan is the next section.
3. **Styles:** no answer; they stay.
4. **Asking for taste:** it should be a step in onboarding. Done; the Today card is removed.
5. **One ✕ can teach a color pairing** (hiding one four-piece outfit was enough for "Denim blue with white" to
   appear under "Ranked lower", because four of its six pairs of pieces are that pairing and each counts): he sees
   no problem with it. Left as it is.

## Fit in Your style: plan (2026-12-03)

Status: **built (2026-12-03)**; what's verified is in [HANDOFF.md](HANDOFF.md). Nadav: "Build it so I can set it
and see that it works. Plan first." Codex reviewed this plan before building; what changed is at the end.

### The problem with just adding a setting

"Regular" is both a cut and what a piece gets when nobody looked, and most pieces in a closet say Regular. A
"fitted or relaxed" setting that only counts pieces tagged slim or relaxed would do nothing he can see. So the
work is two things: the setting, and a fast way to say how his pieces fit.

### What the user gets

On Your style, under Colors and Styles, a third group, **Fit**:

- **"I like my clothes" Fitted / Relaxed.** One or neither; tap again to clear. Each chip shows how many pieces it
  applies to, like the color chips ("Fitted 4", "Relaxed 6").
- **"Set the fit of your pieces"**, with how many still say Regular. It opens a list of every piece of clothing
  (not shoes or accessories), each with its photo, name and the four Fit buttons from the item editor. One tap
  per piece. Pieces that say Regular come first, tops and bottoms before the rest; a row stays where it is while
  its fit is changed, and the taps are saved together when the list is left, so Today works its suggestions out
  again once.
- **A line when nothing can happen yet:** "None of your pieces is tagged relaxed yet, so this changes nothing
  until some are."
- **On Today, the reason:** a suggestion the leaning counted for says "Favored for its relaxed fit". A count
  that moves shows a tag was saved; this shows the preference did something. Not on a stylist's pick (its line
  is the stylist's reason), and not on a card scored before the leaning was switched.

The same group shows in the onboarding step, without the list (the closet is empty there).

### How it changes the order

It follows the rules of Your style: what you say reorders outfits, and never changes the match shown or which
outfits are allowed.

- **A share of its own.** Stated taste is color (0.7), style (0.3) and now fit (0.3), of the 6 points it can move
  an outfit. With all three at their best the sum is 0.95, and at their worst -1, so nothing is clipped and
  setting a fit takes nothing from what was said about colors or styles.
- **What counts.** Each piece of clothing with a fit (top, bottom, one-piece, layers, coat; not shoes), weighted
  by how much of the outfit it is (as for colors). A piece in the fit you like counts for, one in the opposite
  fit counts against, and Regular counts for nothing: fitted is slim; relaxed is relaxed or oversized.
- **Your silhouette isn't marked down in the order.** The match score prefers a balanced silhouette: a loose top
  with loose trousers scores lower than a loose top with fitted ones (`OutfitScorer.fitBalance`). For someone who
  said they like relaxed clothes, that is their look. So in the order, and only there, an outfit whose top and
  bottom are both in the fit you like gets back what the score took for its silhouette (about 2 points for
  loose over loose, 2.7 for two oversized pieces). That is part of what was said, so the whole move still stops
  at the 6 points. The match score and its word ("Great match") stay what they were, by decision 1.
- **A cold trip day sets taste aside**, as a cold day on Today does. The trip's warmest-outfit fallback used to
  order its candidates by taste, so a color or a cut could put a colder outfit first; found in this review, and
  true of colors before fit existed.
- **Nothing set, nothing changes**, as for the rest (decision 4).

### Engine

- `StylePreferences.fit: FitLeaning?` (`fitted`, `relaxed`), chosen with `toggle(_:)`, in `isEmpty`, stored with
  `decodeIfPresent`.
- `StylePreferences.score` adds `fitShare * fitSignal(clothes)`: liked less opposite, over every piece of clothing
  with a fit, Regular included in the whole and in neither side.
- `FitLeaning.likes(_ fit: Fit)` and `dislikes(_:)`; `StylePreferences.likesSilhouette(of:)`.
- `OutfitScorer.score`: `total` and `fit` are untouched. `ranked` adds the relief, capped at what is left of the
  stated points. `ScoreBreakdown.fitPoints` reports what the leaning added to `ranked`, for the line on Today;
  nothing is ordered by it.
- `OutfitGenerator.warmestFallback` searches with `context.withoutStatedTaste`.

### App

- `StylePreferencesEditor`: the Fit group; `fitCounts` beside `pieceCounts`.
- `StyleSummary`: `fitCounts(in:)`, `fitHint`, `fitNote(for:leaning:)`, `fitListOrder`; the one-line summary names
  the fit.
- `PieceFitsView` (new, `Features/Style/`): the list. It keeps the taps and writes only the changed `fit` fields,
  once, when it's left or the app goes to the background.
- `OutfitCard.tasteNote`, set on Today from `fitNote`.
- Today already refreshes on a change of preferences and on a change of a piece's tags.

### Checks

- Engine: nothing set changes nothing; a preferred fit lifts and the opposite lowers; Regular is neutral; shares
  don't clip; `total` never moves; the silhouette is heeded in `ranked` only and only when both pieces are in the
  liked fit; a profile saved before decodes; trips find the same outfits.
- App: counts per fit; the summary line; the list orders Regular first and saves a tap.
- Simulator: set Relaxed on the demo closet and watch Today's order change; set a piece's fit from the list and
  see its count move.

### Not in this version

Fit per category ("fitted tops, relaxed trousers"); length and rise; shoes; learning a fit from reactions.

### From Codex's review of this plan (2026-12-03)

Adopted: the silhouette relief kept inside the stated points (waived in full it could move an outfit 8.45 points
where the rule says 6); taste set aside in the trip's cold fallback; the reason on Today's card, from a number the
engine reports, because a count that moves doesn't show the preference did anything; the list's taps staged and
written once, with a fixed row order and only the fit written; Regular counted in the whole of the outfit, so one
relaxed layer isn't worth as much as an outfit all relaxed; the line for a leaning with no pieces to work with.

Not adopted: starting with a shortcut to "a few familiar pieces" instead of the list. Choosing which few would be
a guess, and the list with Regular first is that shortcut.

### From Codex's review of the code (2026-12-03)

Eight findings on the first pass, all confirmed and fixed:

- **The fit list.** A failed save cleared the taps and left the screen showing fits that weren't stored; the
  taps are now kept, the records put back, and the failure said. The list's rows were fixed at first sight, so a
  piece added behind it never appeared; they now follow the closet without moving. It saved on any interruption
  (a glance at Control Center); now only in the background or on leaving. Its logic moved into `PieceFits`, with a
  test that several taps are one save, one change for Today, and nothing but the fit written.
- **The line on Today.** It said "Ranked higher" also on a stylist's pick and after a swap, where the card's
  place wasn't the engine's doing; it now reads "Favored for its relaxed fit" and isn't shown on a stylist's
  pick. Right after switching from Relaxed to Fitted, old cards claimed the new leaning; the breakdown now
  records the leaning it was scored for (`ScoreBreakdown.fitLeaning`).
- **The hint** claimed "this changes nothing" when pieces cut the other way were still being ranked down.
- **Tests** now pin the relief to the exact points the silhouette cost (with the wrong kit, with an avoided
  color, and at the cap) and check what `fitPoints` reports against what `ranked` got.

A second pass confirmed those and found four more in `PieceFits`, fixed and not sent back: the list is sorted
afresh on each visit; a pending tap for a piece since filed as shoes is dropped; every failed save is said, not
only the first; and the warning clears when nothing is pending. The failed-save path itself has no test.

## The editor, redone (2026-12-04)

Nadav on the beta: "I dont think this part is very ux. Dont like all those buttons, and what does the 5/10 mean on
the fitted relaxed. Think through this again." The sections above describe the chips as first built; this is what
replaced them. The engine is unchanged except that `StylePreferences.fit` is set directly (`toggle(_:)` for the
leaning is gone).

- **Colors:** a grid of swatches under a Love / Avoid switch, no counts. `StyleSummary.closetColors` (was
  `pieceCounts`) splits the palette: the closet's colors, then the rest behind "Colors not in your closet yet".
  In onboarding there is no closet, so all twenty show.
- **Styles:** one row (`StylePreferencesEditor.stylesLine`) opening `StyleChoicesView`, a list with
  `StyleTag.meaning` under each name. At three, the others are dimmed and the list says to take one off.
- **Fit:** Fitted / No preference / Relaxed. The counts left the buttons; `StyleSummary.regularLine` says how many
  pieces are still Regular, under the link to the fit list.
- The design was put to Codex with Nadav's screenshots before building; what it changed and what wasn't adopted
  is in [DECISIONS.md](DECISIONS.md).
- **One way in (2026-12-04):** Settings → Your style. The card on Today went on 2026-12-03 (taste moved into
  onboarding) and the link under Closet → Insights on 2026-12-04, when Nadav found two ways to one screen weird.
