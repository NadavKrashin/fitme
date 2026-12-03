# UX review (2026-12-03)

Nadav asked for the app's UX to be checked together with Codex: is everything clear and intuitive, does it make
people want to stay, or will a new user be confused or overwhelmed and leave?

## How it was done

- **Claude** walked the app in the Simulator (iPhone 18 Pro) as a new user: a fresh install through the first run,
  every tab with an empty closet, then Today, a trip, the closet, Insights and Your style with the demo closet.
- **Codex (gpt-6.2-sol)** was given the same 24 screenshots and the SwiftUI code, and reviewed every screen and
  every user-facing string on its own. It then reviewed the fixes as code (14 findings, all fixed).
- Nobody outside has used the app, so everything here is judgment, not measurement.

## The main finding

**The app asks for too much before it shows an outfit.** The screens are clear one by one, and a filled closet
gives real reasons to come back. But a new user answered five screens, then met a Today whose first outfit was
below the fold, under the weather, a calendar question, the occasion chips and a settings card.

## Fixed now

### The first minutes

| Was | Now |
|---|---|
| "Not now" on the location step, then the system's location question the moment Today opened | Today never asks by itself. The weather card offers **Use my location**; after a refusal it offers **Open Settings**, and picks the weather up when the app comes back with location on |
| Five onboarding screens with no end in sight and no way back | A progress bar and **Back** on every step |
| Colors marked by a hidden cycle: tap once to love, twice to avoid, again to clear | A switch in plain sight, **Colors I love / Colors I avoid**, and one tap adds or removes |
| "Allow" / "Not now" on the AI question | **Allow AI** / **Continue without AI** |
| "Start your closet: photograph your clothes" (sounds like a project) | **Add your first clothes**: "Three photos are enough for a first outfit: a top, bottoms and shoes" |
| Empty Today: a "No weather" card telling you to set a temperature that wasn't on screen | Only the card that adds clothes |
| One shirt added: "Your closet has no shoes yet…" as plain text | "Add shoes to see your first outfit", with the buttons to add them |

### Today

| Was | Now |
|---|---|
| First outfit below the fold | The conditions are one line, "Dressing for 18° · mixed colors", with **Change**. The calendar invitation moved below the suggestions (events from a connected calendar still come first). An outfit is on screen when Today opens |
| The weather card's button wrapped onto two lines and squeezed its text | Button under the text |
| "Get stylist picks" offered with AI off, then an error | Says it needs AI and offers Settings |
| "Favored / Ranked higher for its relaxed fit" | "Matches the relaxed fit you like" |

### Adding clothes

| Was | Now |
|---|---|
| Camera "Done · 3", then an "Inbox" whose "Done" closed it with nothing in the closet | **Review 3 photos**, a list titled **Photos to review**, and **Finish later** while anything waits |
| "Accept all", "Needs tags", "Cutting out and tagging" | **Add 3 ready items**, **Add details**, "Preparing the photo" |
| "Claude returned an unusable answer. Try again or tag it by hand." | "FitMe couldn't fill in the details. Add them yourself or try again." |

### Trips

| Was | Now |
|---|---|
| With an empty closet you could plan a whole trip and only then read "Add clothes to your closet first" | Trips asks for clothes up front and offers to add them |
| The "Next" button was dimmed twice and unreadable | Readable, with "Choose a city to continue" |
| "Dresses all 7 plans across 5 days" | "Every occasion is dressed: 7 across 5 days" |
| "19 pieces" on the trip, "0 of 22 in the bag" on its list | "0 of 22 packed" with "19 pieces from your closet and 3 essentials" under it |
| "Bringing for sure", "a piece that isn't pulling its weight", "Wear this instead" | "Must-pack pieces", "something you could leave at home", "Use this outfit" |

### Closet, Insights, item editor

| Was | Now |
|---|---|
| "Your taste" in Insights, "Your style" everywhere else | "Your style" |
| "Never worn" (FitMe only knows what was logged) | "No wears logged" |
| "Workhorses", "Nothing is stranded" | "Easiest to style", "Nothing is hard to wear" |
| Two unlabeled text fields; "Formality: 4 · Dressy" | **Name**, **Type**, and **Dress code** in words |
| "Statement piece" with no explanation | A line under it saying what it means |
| "30 of 42 are tagged Regular" | "30 of 42 pieces are marked Regular" |

## Proposed, for Nadav to decide

These change how the app is organized, so they weren't done unasked. In the order they'd help a new user most:

1. **An outfit before the homework.** Offer a sample outfit on the welcome screen, and ask for AI, the weather and
   taste at the moment each is useful instead of in a row up front. This would undo part of "taste is asked in
   onboarding", which Nadav chose on 2026-12-03, so it is his call. A smaller version: keep the steps, and show a
   sample Today behind them. **Nadav, 2026-12-03: not now.** Onboarding stays as it is.
2. **A guided first import.** For the first photos only: name, category, add. The other fields (pattern, fit,
   dress code, warmth, fabric, style) under "More details". Today then says "See your first outfit".
3. **Buttons with words on the outfit card.** ♥ and ✕ have no labels; ✕ hides the outfit for good and teaches
   FitMe, which nothing says before the tap. "Save", "Hide", "Wear this".
4. **The trip's headline.** "19 pieces → 114 outfits" is the app's signature line, but 114 is every combination
   the bag can make, and a five-day trip needs seven. "7 outfits planned · 19 pieces" would be read correctly;
   "114 possible combinations" could follow in small print.
5. **The trip wizard's first screen.** Destination, departure and nights first; laundry, luggage and must-pack
   pieces under "Packing options".
6. **The Saved tab.** "Saved" is the tab, the title and a segment inside it. "Outfits", with "Favorites" and "Wear
   history".
7. **Insights opens with what to buy.** Lead with what the closet already does ("Easiest to style"); buying
   suggestions after.
8. **Your style is only in Settings and Insights.** After onboarding nothing on Today leads to it.
   **Nadav, 2026-12-04:** two ways to the same screen is weird. Now Settings only; nothing was added to Today.

## What's good and should stay

Codex's list, which matches what was seen in the Simulator: the collages and the outfit detail (the clothes are
recognizable at a glance, and swapping one piece is easy); both ways to add photos and the batch camera; Days and
Packing list as separate views of a trip; Undo, Bring back and "What FitMe learned", which make personalization
feel manageable; the visual style; and the plain empty states of Welcome and Saved.

## Not checked

- Nothing on a phone. The camera, the system's permission prompts on a real device, and "Open Settings" were not
  exercised (the Simulator showed the location prompt once, before the fix).
- The capture flow was read in code, not walked: the Simulator has no camera, and tagging needs Claude.
- No real user has been watched. The first three testers will say more than this review.
