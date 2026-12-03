# Your style: plan

Status: **planned (2026-12-03), nothing built.** Nadav asked for a way to see and personalize what FitMe thinks he
likes.

## Why

- **Learning is slow and silent.** A new user gets generic suggestions for the first week, which is when they decide
  whether to keep the app. They can't say "I never wear yellow".
- **What was learned can't be corrected.** Insights shows "You skip: beige with grey", which may come from one outfit
  hidden for another reason. The only fix is "Forget what FitMe learned", which drops everything.
- **Hidden outfits are gone for good.** An outfit hidden with ✕ is never suggested again, and there is no list of
  them and no way back after the Undo toast.

## What the user gets

A **Your style** screen, opened from Settings and from Insights (where it replaces the "Your taste" card with a
two-line summary and a link). Three parts:

1. **What you told FitMe.** Set by hand, changeable any time:
   - **Colors:** every color family as a swatch chip with three states: love, fine (the default), avoid.
   - **Fit:** fitted, no preference, relaxed.
   - **Styles:** up to three of minimal, classic, street, sporty, preppy, edgy, boho, romantic, outdoor.
   - The temperature setting stays in Settings; this screen links to it.
2. **What FitMe learned.** From ♥, ✕ and "Wear this":
   - Each liked and skipped color pairing, with up to two of the outfits it came from (saved, worn or hidden), and a
     **Remove** on each pairing.
   - "Forget what FitMe learned" stays, at the bottom.
3. **Hidden outfits.** Every outfit hidden with ✕ that can still be made from the closet, as a small flat-lay, each
   with **Bring back**.

New users also see the first part once, as a skippable step in onboarding, so the first suggestions already lean
their way.

## Decisions

1. **Stated preferences nudge; they never filter.** "Avoid beige" ranks beige outfits lower; it doesn't remove
   them, or a small closet would run out of suggestions and trips would go undressed. The one hard rule stays the
   existing one: a hidden outfit is never suggested.
2. **Stated and learned are kept apart.** What the user said is not overwritten by what was learned, survives
   "Forget what FitMe learned", and is shown separately, so it's always clear why FitMe thinks something.
3. **No preferences, no change.** With nothing set, every score is exactly what it is today.
4. **The color mood on Today (Neutral, Mixed, Colorful) stays.** It's about today; this is about always.

## Engine

- **`StylePreferences`** (new, `Codable`), held in `StyleProfile.preferences`:
  `lovedColors` and `avoidedColors` (`Set<ColorFamily>`), `fit` (`fitted`, `relaxed` or nil), `styles`
  (`Set<StyleTag>`). Like `temperatureFeel`, it is set by the user: it survives `forgetLearned()` and doesn't count
  toward `isEmpty`.
- **Scoring:** a new `ScoreBreakdown.preference`, 0...1 with 0.5 neutral, moves the total by up to
  `ScoreWeights.statedPoints` (6; learned taste moves it by up to 8), added on top of the blend exactly as
  `affinity` is. It is the weighted average of the parts the user set:
  - **Color (0.5):** over the outfit's pieces, by main color family: +1 loved, −1 avoided, 0 otherwise; averaged.
  - **Style (0.3):** over the tagged pieces: +1 when a piece carries a chosen style, 0 otherwise; averaged.
  - **Fit (0.2):** over the top and bottom: fitted likes slim and regular and dislikes relaxed and oversized;
    relaxed the reverse; averaged.
- Trips, swaps and the closet analysis already score with the profile, so trips follow the preferences too. The
  closet analysis ignores taste today and keeps ignoring it.
- **Correcting what was learned:**
  - `StyleProfile.forget(colorPairing:)` drops one color pairing. The item-pair opinions from the same reactions
    stay; they belong to those exact pieces and fade on their own.
  - Bringing back a hidden outfit removes it from `rejectedOutfitIDs` and takes back the ✕'s nudge. That needs the
    date of the ✕, so a new `rejectedOn: [String: Date]` is kept from now on; for an outfit hidden before this, only
    the ID is removed and the small nudge fades on its own.
- **Examples for a pairing:** `StyleProfile.shows(_:in:)` says whether an outfit has two pieces in a pairing's two
  color families (the rule the learning itself uses), so the app can pick examples from saved, worn and hidden
  outfits.

## App

- **`Features/Style/`:** `StyleView` and an `@Observable` `StyleModel` (preferences, pairings with examples,
  hidden outfits), writing through `FeedbackRecorder` (`setPreferences`, `forget(pairing:)`, `bringBack(outfit:)`).
- **Insights:** "Your taste" becomes a summary ("3 colors you love, 2 you avoid · 4 learned pairings") and a link.
- **Settings:** a "Your style" row above Temperature.
- **Onboarding:** a `style` step after the weather step, with the colors and styles pickers and "Skip".
- **Today:** suggestions refresh when preferences change.
- **Stylist:** the brief gets one line ("Loves navy and olive, avoids yellow, prefers relaxed fits, leans minimal").

## Stored data

- `StyleProfile` is stored as JSON. `preferences` and `rejectedOn` are added with `decodeIfPresent` and defaults,
  with a test that decodes a profile saved today.
- Nothing else changes; saved outfits, wear history and hidden outfit IDs are read as they are.

## Not in this version

A per-piece "never suggest" or "favorite"; learning fit and style from reactions; different preferences per
occasion; how dressy you like to be; editing the opinion about one pair of pieces.

## Milestones

1. **Engine:** `StylePreferences`, the `preference` score, forgetting a pairing, `rejectedOn` and bringing back.
2. **Your style, part 1:** the screen with "What you told FitMe", its links from Settings and Insights, Today's
   refresh, the stylist's line.
3. **Parts 2 and 3:** learned pairings with examples and Remove; hidden outfits with Bring back.
4. **Onboarding step.**

Each milestone ends with tests, a Codex review and a look in the Simulator.

## Checks

- Engine: scores unchanged with no preferences; a loved color lifts and an avoided one lowers the same outfit; an
  avoided color still appears when nothing else fits; the three parts weigh as stated; preferences survive
  "forget"; forgetting one pairing leaves the others; bringing back with and without a date; old profiles decode.
- App: the model's edits persist; examples come only from outfits that show the pairing; a hidden outfit whose
  clothes were deleted isn't listed; onboarding can be skipped; Today refreshes.
- Simulator: set colors and see Today change; remove a pairing; hide an outfit on Today and bring it back.

## Open questions for Nadav

1. **Onboarding:** add the style step for new users (one more screen, skippable)? Recommended: yes.
2. **Strength:** stated preferences move a score by up to 6 points and learned taste by up to 8. Should what you say
   count more than what FitMe learns? Recommended: start as planned and judge on real suggestions.
