# Accessories: plan

Status: **step 1 is built (2026-12-03)**; what's verified and what isn't is in [HANDOFF.md](HANDOFF.md). Step 2
(jewelry and watches) is not started.

## Why

A real outfit includes a bag, and often a belt, a scarf or a hat. Today the closet accepts bags and accessories, but
`Rules.isEligible` rejects them, so no outfit or trip ever uses them. Other closet apps support accessories, so this
makes FitMe complete; it isn't what makes it different.

## Steps

1. **Bags, hats, scarves and belts** (this plan). They photograph well and have clear rules.
2. **Jewelry and watches**, later. Small shiny pieces need a capture test on a real phone first, and they're chosen
   by metal tone and occasion more than by colour. Sunglasses, gloves and ties wait for this step too. Until then
   they stay in the `accessory` category, which nothing styles.

## Step 1 design

### Words

- **Core**: what makes the outfit (top, bottom, one-piece, layers, shoes). Unchanged.
- **Extras**: the accessories the engine styles (bag, hat, scarf, belt).

### Decisions

1. **New categories, not a sub-kind.** `ItemCategory` gains `hat`, `scarf` and `belt` beside `bag`. `accessory` stays
   for everything not styled yet. A category is one field the tagger fills and the closet groups by, and a top can
   never be "a hat". Warmth tells a beanie (3+) from a cap or sun hat (1–2), and a wool scarf from a silk one.
2. **An outfit is its clothes; extras finish it.** `Outfit.items` stays the clothes and shoes, and a separate
   `Outfit.extras` holds the bag, hat, scarf and belt, so no rule, score or packing step can read an extra by
   accident. `Outfit.allItems` is both, for showing and storing. `Outfit.id` is unchanged (the clothes), so saved
   outfits, hidden outfits, wear history, the stylist's picks and planned trip days keep their identity whatever bag
   goes with them, and every stored ID stays valid. `Outfit.compositionID` (clothes and extras) tells two versions of
   one outfit apart where they sit side by side, as in the swap options. Two outfits with different bags are not
   equal, as values or as scored outfits.
3. **Scoring doesn't change.** Extras are chosen after the outfits are ranked and diversified, so today's suggestions
   are the same outfits in the same order, with extras added.
4. **A finishing pass picks at most one of each kind**, and only when it suits: no extra is better than a wrong one.
5. **Trips pack as few extras as finish the most days**, at most two of a kind chosen automatically, after the
   clothes are chosen.

What follows from decision 2, on purpose: the ♥ and "Wearing today" belong to the clothes. Save an outfit with one
bag and the same clothes with another bag also show as saved; Saved keeps the version first saved.

### Engine: `Finishing` (new, pure)

`Finishing.finish(outfit, from: pool, context:) -> Outfit` adds extras from `pool` to an outfit's clothes.

**Hard rules** decide whether an extra is worn at all:

| Kind | Worn when |
|---|---|
| All | Available. Formality within the occasion's range ±1 and passes `Rules.suitsDressCode` (as for clothes). Within a step and a half of the clothes' average formality. No `sporty` or `outdoor` gear at work, smart casual, a date or a formal event. Its color goes with every color worn (below), and its style mixes with the clothes. |
| Bag | A run or the gym needs a `sporty` bag; a hike a `sporty` or `outdoor` one. A `sporty` bag (a gym duffel) only for sport, a hike, the beach or travel. Not suede in rain. |
| Hat, warm (warmth ≥ 3) | The coldest the day gets feels below 8°. A run needs a `sporty` one. |
| Hat, light (warmth ≤ 2) | Casual, travel, sport, hike or beach, and either dry with the warmest the day gets at 24° or more (16° on a hike), or raining and the hat is water resistant. A run needs a `sporty` one. |
| Scarf, warm (warmth ≥ 3) | The coldest the day gets feels below 10°; not sport or beach. |
| Scarf, light (warmth ≤ 2) | The coldest the day gets feels 10° to 18°; not sport, hike or beach. |
| Belt | Trousers that take one: formality 2 to 4 (black-tie trousers wear none), not `sporty` or `swim`, and not a skirt, leggings or joggers by name. Not sport or beach. A black or brown belt with black or brown shoes of the other leather is left out from smart casual up. |
| Pattern, statement | A boldly patterned extra only when nothing else worn is boldly patterned; a statement extra only when nothing else worn is a statement. |

Temperatures are `dressingWeather`, so the person's own temperature setting applies. A hat or scarf goes on for the
cold hour and comes off after, so it's judged at the day's extremes (`Weather.lowestC`, `highestC`) even when the day
swings too little to change the clothes.

**Color**: every color of the extra that reads at a glance is judged, and the weakest decides. A neutral goes with
anything (0.95, or 1 when it repeats a color already worn). An accent is judged against every color worn with
`StyleColor.pairing` (or the hue score), and the weakest pair is its score; an accent that leaves the look with
three accent colors or more costs 0.15. The Colorful mood applies as it does to clothes; in the Neutral mood no
accent extra is worn at all. Below 0.7 the extra is left out. A belt whose leather can be compared with the shoes
(both black or brown, and neither known to be made of something else) is judged on that alone: the same leather 1,
the other 0.85 with casual clothes.

**Style**: the extra's tags against each tagged piece of clothing (`StyleTag.bestMix`), weakest counting as much as
the average; below 0.7 it's left out. Untagged pieces go with anything.

**Ranking** among the extras that pass: 0.4 color + 0.35 dress code + 0.25 style, ties to the lower ID. Kinds are
chosen in a fixed order (scarf, hat, bag, belt), each judged against the extras already chosen. No rotation and no
learning for extras in this step.

### Engine: generator

- `suggest` finishes each outfit after diversifying, keeping its score and its "not warm enough" mark.
- `suggest(mustInclude:)` with an extra ("Outfits with this" on a bag): outfits the extra suits are kept *before*
  diversifying and the limit, and it is worn in each. Partial outfits it can never suit (a color that clashes, a
  pattern or statement already used up) are dropped before the beam is cut, so they don't crowd out the rest.
- `swaps(replacing:)`: for clothes, as today; the outfit's extras stay when they still suit, are replaced by the best
  of their kind when they don't, and a kind the outfit didn't have isn't added (so "without it" holds). For an extra:
  the others of its kind that suit, best first, plus "without it".
- `additions(of:to:)`: the outfit with each extra of a kind it goes without, for "Add" in the outfit's detail.
- Editing only the extras keeps the score and the "not warm enough" mark.
- `alternatives` (trips) finishes from the pool it is given, so only packed extras appear.

### Engine: packing

- The clothes are packed and assigned exactly as today, from clothes only. Extras the user is bringing join the bag
  afterwards, so they never take a shirt's place under an item limit.
- `pack`: then, kind by kind in the finishing order, compare every choice of none, one or two extras of that kind
  (beyond those the user is bringing) by: most slots finished, then fewest pieces, then lowest packing cost (which
  rises for pieces that came home unworn), then best fit. Each slot is judged in its own day's weather with the
  extras already chosen for it. Automatic extras stop at `maxItems`. Pieces the user is bringing always stay.
- `plan(packed:)` (after the user edits the bag) finishes from the extras in the bag only.
- `PackingResult.items` includes the extras. `outfitCount` still counts distinct outfits by their clothes.
- Known limit: a trip day is dressed for the middle of its range (`DailyWeather.dressFor`), so a beanie for a cold
  morning or a cap for a hot afternoon can be missed on a day that swings.

### App

- **Tagging**: the prompt names the new categories and how to set warmth, formality, style and water resistance for
  them. The schema is built from the enum, so it follows.
- **Closet, filters, item editor, packing list**: new sections come from `ItemCategory.allCases`. Titles and symbols
  for the three categories; fit is hidden and left out of descriptions for anything that isn't clothing.
- **Outfit card and collage**: extras in a small third column, and named in their own line ("With navy canvas tote
  and brown leather belt"). The collage's columns shrink together when they'd be wider than the card.
- **Outfit detail**: extras listed after the shoes with their own role, each swappable, with "Without it". A kind
  the outfit goes without, when the closet has one that suits, gets an "Add" row, so an extra taken off can come
  back. Options for an extra don't show a match rating (it's the same for all of them).
- **Trips**: the wizard's "bring for sure" picker, the packing list's "Add from closet" and the capsule reviewer
  offer extras too. Repeats are judged on clothes only, with one shared rule (`Item.isWornOncePerCycle`).
- **Stylist**: it is shown, and explains, the clothes only, so its reason holds when the user changes a bag. A pick
  of clothes already suggested wears the extras that suggestion has, and an extras-only edit changes both cards.
- **Saved**: an outfit whose clothes were mostly deleted is hidden even if its extras survive.
- **Demo closet**: three bags, two hats, a scarf and two belts, with product photos.

### Stored data

- `ItemRecord.category` gains cases; existing rows decode unchanged. No new stored properties anywhere.
- Stored item lists (`SavedOutfit`, `WearEntry`, `PlannedOutfit`) hold `allItems`, so what was shown is what's kept
  and wearing an outfit counts a wear for its bag. Stored outfits are never finished again on read.
- A hat or belt filed under Accessories before this stays unstyled until its category is edited.

### Not in step 1

Adding an extra the rules don't allow (a cap on a mild day); extras changing the score; learning which bag you like;
belts on dresses and skirts; sun or wind (the forecast kept is temperature and rain); swapping one extra on a trip
day (a trip swap changes the whole outfit).

### From Codex's review of this plan (2026-12-03)

Adopted: extras as a separate field (not inside `items`); hard rules and budgets instead of one product with a
cut-off; anchored suggestions filtered before the limit; a clothes swap keeps deliberate extra choices; packing
compares singles and pairs instead of a greedy cover, in each day's own weather; the gear, suede, rain-hat, black-tie
and leather-tone rules; the Saved guard; shared helpers.

Not adopted, and why: an exact-composition `id` (every existing use of `id` means "these clothes", and old stored IDs
must keep matching; `compositionID` covers the two places that need the difference). An editable "takes a belt"
flag on items (a new stored field and tagger question for one rule; the name check and "Without it" cover it for
now).

Already true before this work, noticed in the review and left alone: swapping an outfit from a stylist pick changes
the ordinary suggestion with the same clothes, not the pick; a trip's worn day can still be swapped; undoing wears
out of order can restore an older date; `like` learns twice if called twice. They are listed in HANDOFF.

### From Codex's review of the code (2026-12-03)

Twelve findings, all confirmed and fixed with tests: extra-only edits lost the "not warm enough" mark; a bag the
user brings took room from the clothes under an item limit; "Outfits with this" on a bag could come back empty when
the best pairs clashed with it; a replacement could push out an extra that still suited; a dress with a jacket and a
bag overflowed the collage; only an extra's main color was judged; hats and scarves ignored small swings; a canvas
belt was matched like leather; the swap limit; two bags through `additions`; and two tests that asserted too little.
Found in the Simulator and fixed: a gym duffel as the everyday bag, no way to put back an extra taken off, and a
five-line caption on cold days.

A second pass on those fixes found seven more, also fixed with tests: the early pruning ruled a belt out on color
before its shoes were known; an extras-only edit rescored the card with what was learned since; "Add" on a stylist
pick changed a different card; a muted accent passed in the Neutral mood; a two-color extra could bring a look to
three accents; a trip day whose clothes were deleted still counted as an outfit because its bag survived; and a
test depended on the phone's language. A third pass found two more in how a stylist pick stays in step with its
suggestion; both are fixed (the two bullets under Stylist above).

## Checks

- Engine tests for every rule, the ranking, one-per-kind, determinism, unchanged IDs and scores, the generator paths
  above, and packing (a pair that beats the greedy pick, the limit, brought pieces, a hand-edited bag).
- App tests: tagging schema, a symbol exists for every category, wearing counts the bag, a saved outfit stays saved
  with another bag, trips keep extras through `applying` and `replan`.
- Simulator: Today with the demo closet on a cold day and a hot day; an outfit's detail and an extra swap; a trip's
  packing list.
- Not checkable here: how well the camera cut-out handles a belt or a scarf on a real phone.
