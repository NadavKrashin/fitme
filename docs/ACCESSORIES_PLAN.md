# Accessories: plan

Status: **steps 1 and 2 are built (2026-12-03)**; what's verified and what isn't is in [HANDOFF.md](HANDOFF.md).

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

## Step 2 design: watches and jewelry

Status: **built (2026-12-03)**; the plan was reviewed by Codex before building and the code after (both at the end
of this section). What's verified and what isn't is in [HANDOFF.md](HANDOFF.md).
Nadav asked for it next. Sunglasses, gloves and ties stay in `accessory`; nobody asked for them and each needs its
own rule (sun, cold hands, a collar).

### What makes these different from step 1

- **A photo can't measure their color.** Polished steel or gold measures as whatever it reflects, so the color
  clusters of a watch or a chain can't be trusted the way a bag's can.
- **People own few and wear the same one most days.** With one watch, the right behaviour is to show it whenever it
  isn't wrong (not at the gym unless it's a sports watch), not to hold it back for a perfect match.
- **They're small.** They never set an outfit's palette, so they don't count as a color worn when a bag or scarf is
  judged.

### Decisions

1. **Two new categories: `watch` and `jewelry`.** Both are extras (`isExtra`). FitMe suggests at most one watch and
   at most one piece of jewelry for an outfit, like every other kind; necklace, bracelet, ring and earrings are the
   piece's type (`subcategory`), and a pair of earrings is one piece. This is a rule of suggesting and editing, not
   of storage. Its cost is real for someone who wears studs and a ring every day; it's listed under "Not in step 2".
2. **A new field, `Item.metal: MetalTone?`**: what the metal looks like, not what it's made of. `gold` (yellow gold,
   brass), `silver` (silver, steel, white gold, platinum), `rose` (rose gold, copper), `mixed` (two-tone) and `none`
   (no metal showing: beads, cord, a rubber sports watch). Nil when it isn't known: every piece from before this,
   and a piece the tagger couldn't tell. The tagger sets it; the item editor shows it for watches and jewelry.
3. **Scoring and identity don't change**, as in step 1: watch and jewelry are extras, chosen after the outfits are
   ranked, outside `Outfit.id`.
4. **Chosen last**: `Finishing.order` becomes scarf, hat, bag, belt, watch, jewelry.

### Rules

| Kind | Worn when |
|---|---|
| Both | Everything that holds for all extras in step 1: available, formality within the occasion's range ±1 and the dress code, within a step and a half of the clothes, no `sporty` or `outdoor` gear on dressed-up occasions, pattern and statement budgets, style mix. |
| Watch | A run or the gym: only a `sporty` one. A hike or the beach: `sporty` or `outdoor`. A `sporty` watch (a fitness tracker, a rubber sports watch) elsewhere only for casual and travel. |
| Jewelry | Not suggested for sport, a hike or the beach. That's a cautious default, not a verdict on studs or a ring; it can't be added there either (see "Not in step 2"). |
| Both, at a formal event | Smart casual (3) and up, where other extras need dressy (4): people own one watch, and an everyday steel one goes with a suit. Not on a canvas strap or other casual-only material. |

The beach means dry wear: FitMe doesn't judge whether a watch can go in the water. And the table isn't the whole
test: an everyday steel watch (formality 3) is inside the beach's range but two steps from swim shorts, so the
"within a step and a half of the clothes" rule still leaves it out.

**Color.** A watch or a piece of jewelry never brings a clash:

- **Metal or unknown** (`metal` is a tone, or nil): its measured colors aren't read at all. It goes with any
  clothes, as a neutral does (0.95).
- **Known to show no metal** (`metal == .none`): judged by its colors like a bag (`colorFit`), Neutral mood
  included.
- **Metals worn together are a preference, never a reason to leave a piece out.** Against the other metal piece
  worn (the watch when jewelry is judged, and the jewelry when a watch is): the same tone 1, gold with rose, or
  mixed with anything, 0.97, gold or rose with silver 0.9; this multiplies the color above. It's symmetric, so the
  same pair gets the same answer whichever is chosen first ("Outfits with this ring", a watch swap).

**What counts as worn:** a watch or piece of jewelry is never among the colors worn when another extra is judged
(`colorFit`'s pairing and its three-accent count), whatever its metal and in whatever order the pieces are chosen.
Its pattern and statement still count toward the budgets, and the tagger is told that reflections, a dial's logo
and ordinary links are neither a bold pattern nor a statement.

**Ranking** among those that pass is step 1's blend (color, dress code, style), ties to the lower ID.

### Packing

- Watch and jewelry join the kind-by-kind pass after the belt, unchanged: beyond what the user is bringing, none,
  one or two of a kind, by most slots finished, then fewest pieces, then cost, then fit. Costs (watch 0.2, jewelry
  0.1) only break ties; a second watch is packed only when it finishes a day the first can't.
- The limits are limits on what FitMe adds: pieces the user brings always stay (and can take the bag past
  `maxItems`), a bag edited by hand is never pruned, and with the bag at `maxItems` no watch or jewelry is added.
- The pass stays greedy across kinds: a watch chosen first can use the last place under a limit, or the one
  statement, that a piece of jewelry would have had.

### App

- **Tagging**: the prompt names the two categories (jewelry and watches leave `accessory`) and asks for `metal`,
  answering "unknown" when it can't tell (stored as nil). Formality: 1 a fitness tracker or rubber sports watch; 2 a
  field or dive watch, beads, cord or leather jewelry; 3 an everyday steel or leather-strap watch, a plain chain,
  studs, a signet ring; 4 a slim dress watch, pearls, fine jewelry; 5 evening jewelry. Style: a fitness tracker or
  rubber sports watch is `sporty`, a field watch on a canvas strap `outdoor`. Warmth 1, fit regular.
- **Item editor**: a Metal picker for watches and jewelry ("Not sure" is nil).
- **Closet, filters, pickers**: sections "Watches" and "Jewelry" from `ItemCategory.allCases`; symbols for both.
- **Outfit card**: the caption names at most three extras, in the order they're listed in the outfit's detail,
  then "and N more". The collage sizes its extras column for the number of extras, so six fit the height of the
  card.
- **Outfit detail**: rows, swap, "Without it" and "Add" work per kind as they do for a bag.
- **Stylist**: Today's stylist still sees the clothes only. The trip reviewer sees everything packed: a metal piece
  is described by its metal tone instead of measured colors, and the prompt says extras finish an outfit and never
  fix a day without one.
- **Demo closet**: three watches (steel, a gold dress watch, a black fitness tracker) and two pieces of jewelry (a
  silver chain, a gold cuff) are written and wait for photos: every demo piece must have one
  (`DemoClosetTests`), and photos cost image credits that need Nadav's OK. Until then the demo closet has none.

  ```json
  {"id": "x09", "name": "Steel watch", "category": "watch", "subcategory": "watch", "colors": [{"hex": "#B4B8BE"}], "metal": "silver", "formality": 3, "warmth": 1, "styleTags": ["classic"], "waterResistant": true},
  {"id": "x10", "name": "Gold dress watch", "category": "watch", "subcategory": "dress watch", "colors": [{"hex": "#5C3B26"}], "fabric": "leather", "metal": "gold", "formality": 4, "warmth": 1, "styleTags": ["classic"]},
  {"id": "x11", "name": "Black fitness tracker", "category": "watch", "subcategory": "fitness tracker", "colors": [{"hex": "#1A1A1A"}], "metal": "none", "formality": 1, "warmth": 1, "styleTags": ["sporty"], "waterResistant": true},
  {"id": "x12", "name": "Silver chain necklace", "category": "jewelry", "subcategory": "necklace", "colors": [{"hex": "#C4C6CA"}], "metal": "silver", "formality": 3, "warmth": 1, "styleTags": ["minimal"]},
  {"id": "x13", "name": "Gold cuff bracelet", "category": "jewelry", "subcategory": "bracelet", "colors": [{"hex": "#C9A44C"}], "metal": "gold", "formality": 3, "warmth": 1, "styleTags": ["classic"]}
  ```

### Stored data

- `ItemRecord.category` gains two cases, and `ItemRecord.metal` is a new optional property, nil for every existing
  row. `Item` and the capture draft's `ItemTags` decode without it.
- Stored outfits keep what was saved or worn and are never finished again on read, as in step 1.
- A watch or necklace filed under Other accessories before this stays unstyled until its category is edited.

### Not in step 2

- More than one piece of jewelry in an outfit (earrings with a necklace), and adding jewelry or a watch the rules
  leave out (a ring at the beach).
- Matching a leather strap to the shoes. A watch's measured color may be its dial or case, so the strap's leather
  can't be read reliably without another field.
- Choosing gold or silver by the clothes' colors. Whether black, white and grey "lean cool" is doubtful, and green
  and pink go either way; with no reliable rule it's left out.
- Necklines; a belt buckle's or a bag's hardware; skin tone; sunglasses, gloves, ties; learning which watch you
  like.

### Not checkable here

Whether the camera cut-out keeps a thin chain or a watch on a real phone, and how well the tagger tells metal tones
apart. Both need Nadav's phone.

### From Codex's review of this plan (2026-12-03)

Adopted: metals worn together as a small symmetric preference instead of a veto (the veto gave different answers
depending on which piece was chosen first); watches and jewelry kept out of the colors worn in every path, not only
by choosing them last; an explicit `none` beside nil, and unknown metal treated as neutral instead of falling back
to the measured colors the field exists to avoid; the tagger told what isn't a pattern or a statement; the beach
rule without water resistance; the collage sized by the number of extras and the caption's three named in a stated
order; the packing limits written as limits on what FitMe adds; the trip reviewer told about metal and that extras
aren't fixes; one jewelry category, with the limit stated as a rule of suggesting.

Dropped on its advice: the leather-strap rule and the warm/cool table (both under "Not in step 2").

### From Codex's review of the code (2026-12-03)

Nine findings on the first pass, all confirmed. One was already fixed while it reviewed (a shirt's "none" from the
tagger was kept as "no metal", so a watch re-filed from another category started as "No metal"; metal is now kept
for watches and jewelry only). The rest, fixed with tests:

- **Reflections still showed outside the engine.** A steel watch photographed near a red shirt was offered and
  found under Red in the closet's filters, drawn as a red tile when it had no photo, and listed under Colors in
  its editor. `Item.trustedColors` is what those read now; a metal piece's tile is drawn in its metal.
- **Today didn't notice an edit made from an outfit's detail.** Its refresh key held the closet's item IDs, so
  changing a watch's metal (or, as it turned out, any tag, or sending a piece to the laundry) with Today still on
  screen left the old suggestions up. The key now compares the pieces by their tags (`Item.hasSameTags`:
  everything but the wear history, so "Wear this" still doesn't reshuffle the list). This gap is older than
  watches.
- **A first run closed part way never asked for taste** (from the onboarding change, `495c540`): answering the AI
  question and closing the app made the next launch treat the person as someone from before onboarding existed.
  Onboarding now records the step it reached and goes on from there.
- **The rubric called a black case "no metal"**, which sends a coated steel watch back to its measured colors. It
  now says "unknown" for a black or coated case.
- **The Fit note promised silhouette balancing on a coat or a dress**, where only the top and trousers are
  scored. The second sentence shows for those two only.
- **Three tests asserted too little:** the store test read back through the context that wrote; the "outfits with
  this watch" test had one watch and clothes its measured color didn't clash with; the trip test had no item
  limit. Each now fails without the code it covers.

A second pass confirmed those and found five more, in what the fixes opened up. All fixed with tests seen failing
first:

- **Today refreshing on an edit exposed two stale copies.** "Outfits with this watch" kept searching with the watch
  as it was when the screen opened, so one just sent to the laundry was still required in every result; the
  search now takes the item from the closet as it is. And an outfit's detail left open during the edit kept its
  old pieces, so a swap made there afterwards could put the watch back on Today; the open outfit now follows its
  pieces' tags and drops an extra that became unavailable (`OutfitDetailView.current`).
- **A new photo of a metal watch re-ran Today** though its measured colors style nothing. The refresh key ignores
  them for a piece judged by its metal.
- **Onboarding's resume had two gaps:** a first run left on the build before this one has no step on record, and
  was still taken for an old install; and the AI answer is saved a moment before the step, so closing in between
  asked the question twice. A launch now reads three things (clothes, a step on record, the AI answer) and the
  four cases are written out on `OnboardingModel.init`.

A third pass, on those five, found three more in the open outfit's detail; fixed with tests seen failing first,
and not sent back again:

- An extra filed as clothing from there (a scarf as a layer) joined the outfit's clothes and changed which outfit
  it was. An extra filed under another category, deleted or sent to the laundry now leaves the open outfit.
- One piece of clothing filed elsewhere froze every other piece at its old tags. Each piece now follows its own
  edits, and only the re-filed one keeps its place as it was.
- When the edit took the outfit off Today (its shoes in the laundry), the detail still offered swaps that changed
  nothing. It now offers swaps only while the outfit is still suggested (`TodayModel.isSuggested`), and says so
  when it isn't.

## Checks

- Engine tests for every rule, the ranking, one-per-kind, determinism, unchanged IDs and scores, the generator paths
  above, and packing (a pair that beats the greedy pick, the limit, brought pieces, a hand-edited bag).
- App tests: tagging schema, a symbol exists for every category, wearing counts the bag, a saved outfit stays saved
  with another bag, trips keep extras through `applying` and `replan`.
- Simulator: Today with the demo closet on a cold day and a hot day; an outfit's detail and an extra swap; a trip's
  packing list.
- Not checkable here: how well the camera cut-out handles a belt or a scarf on a real phone.
