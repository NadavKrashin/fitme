# FitMe Social: plan

_2026-12-03. Drafted by Claude; reviewed twice by Codex (`gpt-6.2-sol`): once on the idea, once on this plan.
Status: **on hold, nothing built**._

> **On hold since 2026-12-03 (Nadav).** FitMe has no users yet, so the network waits. First: make the current app
> better and get its first users. Come back to this plan when people are using FitMe; S1 (Make it mine, sending a
> fit to a friend) is the natural place to restart, because it needs no server and brings people in.

A social network for fits: people share outfits, pieces and trip capsules built from their real closets, and anyone
who likes one can **make it from their own closet** or **grab the pieces** they're missing. Everything FitMe does
today (closet, suggestions, packing) keeps working, signed in or not.

## 1. The owner's decisions (2026-12-03)

| Question | Decision |
|---|---|
| Goal | **Build a real network**: accounts, a backend, a feed and moderation. |
| Audience | **A profile is public or private.** Public: anyone can see and follow. Private: only followers you approve. |
| Post format | **A collage of cataloged pieces, plus an optional photo** of the fit being worn. |
| "Grab it" | **Both equally**: make it from my closet, and links to buy the pieces. |
| Comments | **Not now.** Kept as an option for a second version. |
| Seed looks | **A few, not a requirement.** The network should grow from what people share, not from curated content. |

Both reviewers advised testing demand before committing (share links first, a network only if people use them). The
owner chose to commit. The plan honours that and keeps one piece of the advice: the part only FitMe can do ships
first, each milestone is useful alone, and there is a check before the next.

## 2. Why this can be different

A feed of outfit photos already exists: Whering (social closet, 9M+ users by its own count), UNIFORM (tag items so
others recreate the look), Fitdrop (pieces tagged with brand and buy link), Acloset (community), and LTK / ShopMy for
"followers buy what creators wear". FitMe doesn't win by being another feed.

What FitMe has that they don't: every post is **structured** (cataloged pieces with measured colors, pattern, fabric,
fit, formality, warmth and style tags), and every viewer has a **structured closet and an outfit engine**:

1. **Make it mine.** Any fit → rebuilt from the viewer's closet: "you own 3 of 4; your navy overshirt is similar;
   missing: brown loafers", checked against the viewer's weather and occasion.
2. **How do people wear this?** From any item in the closet: fits by others built around a similar piece.
3. **Shared trip capsules.** "7 days, carry-on, 11 pieces → 14 outfits" as a post; the viewer packs their own trip
   with it as the brief.
4. **A feed that knows your closet.** Each fit labelled with how much of it the viewer can make.
5. **Grab with a reason** (later, once tested): a buy link next to what the piece would add to the viewer's closet.

Posting is cheap: "Wear this" and ♥ already create the outfit. Sharing still needs a new export step (choose what
to show, check the images, preview).

## 3. The product

### Accounts and profiles
- **Optional.** Signed out, FitMe works exactly as today. Sign in with Apple is needed only to post, follow, like or
  save to the network. Viewing a public link needs neither the app nor an account.
- **Profile:** handle, display name, optional avatar and one-line bio, public or private, counts.
- **Follow:** instant for public profiles, a request for private ones.

### Who sees what
One server function decides this for every way of reading (feed, profile, post, image, saved list, counts, web page,
link preview), and each row below is a test.

| Situation | Result |
|---|---|
| Public profile | Everyone, signed in or not, sees the profile and its posts. |
| Private profile, not a follower (or request pending) | Handle, name, avatar and counts only. No posts, no images. |
| Private profile, approved follower | Everything. |
| Public → private | Existing followers stay. Web pages and link previews stop working at once. Saves and likes by non-followers stop showing the posts. |
| A follower is removed | They lose access at once, including to posts they saved. |
| Block | Signed in, each side disappears from the other everywhere. A public page can still be opened signed out; the app says so when you block. |
| Post or account deleted | Posts, images, likes and saves of them are removed for everyone; image caches are purged. |

### Posts
| Type | What it is | Milestone |
|---|---|---|
| **Fit** | An outfit collage (required) + caption and occasion. The optional worn photo comes later. | S3 (photo: S6) |
| **Piece** | One cataloged item, with brand and link. | S4 |
| **Capsule** | A packed trip: the pieces, outfit count, days, luggage, season. No dates or places unless added. | S5 |

A post carries **snapshots of its pieces** in a versioned format (`SharedPiece` v1) with new IDs; nothing points back
into the poster's closet. Fields: name, category, subcategory, colors, pattern, fabric, fit, formality, warmth,
water resistance, style tags, statement flag, brand, link, image.

### Actions
♥ like, save, **Make it mine**, **Grab** (links), follow, share (a link), report, block.

### Feeds
- **Following:** newest first.
- **Explore** (S4): public posts, filters for occasion and season, search by piece. "You can make 3 of 4" labels
  are computed on the phone for the posts on screen; the feed is not ranked by closet.
- **Web pages** (S4): every public post and profile gets a page with a preview image and "Open in FitMe". This
  needs a domain the owner controls; today's site is static GitHub Pages, which can't open links in the app.

### Make it mine (the core)
A new pure engine component, `LookMatcher`, in `Packages/FitEngine`:

- **Input:** the look's pieces, the viewer's closet, an `OutfitContext`.
- **Slots:** a base (top and bottom, or a one-piece) and shoes are required; layers are optional. A look built on a
  one-piece only matches a one-piece.
- **Search over whole outfits, not piece by piece:** choose one owned item per slot (each used once) to maximise
  total resemblance among outfits the viewer's `Rules` accept, with deterministic tie-breaks. Resemblance per piece
  compares the whole palette (OKLab, weighted by proportion), pattern, fabric, fit, formality, warmth and style tags;
  a missing tag counts as neutral. Thresholds are set per category from labelled fixture pairs.
- **Wording:** "similar piece", never "you have this", unless the brand and product link are the same.
- **When it doesn't work, it says so:**
  - partial: "2 of 4: nothing like the loafers in your closet"
  - none: "Nothing close in your closet yet"
  - right outfit, wrong day: "This works, but it's too warm for today's 24°"
  - never a too-cold fallback, and never an outfit the viewer rejected with ✕.
- **Output:** `LookMatch` (per-slot result, the outfit if there is one, coverage, what's missing). Deterministic,
  tested on fixture closets, no network.

The result is an ordinary outfit: save it, wear it, swap a piece.

### Grab
- A piece shows its brand and link when the poster added them (`ItemRecord.brand`, `productURL`).
- **Links are user input and are moderated:** HTTPS only, checked and normalised on the server, limited at first to
  a list of known shops, shown with their hostname, re-checked when edited.
- The numeric gap check ("adds 9 outfits") waits for S4: `ClosetAnalyzer.analyze(_:candidates:)` can take a shared
  piece, but it skips near-owned items, counts looks over typical days from a bounded search, and is slow enough to
  need testing before it sits next to a buy button.
- **Affiliate links** are not in this epic.

## 4. Privacy

**What's true today:** the closet is stored on the phone. Photos go to Claude for tagging (with consent), and
location or trip cities go to Open-Meteo for weather. There are no accounts.

**What changes:** an optional account, and **only what you post is shared with other people**, after a preview of
exactly what they'll see and who "they" are.

- **Never uploaded to the network:** the closet as a whole, original photos, wear history, the style profile, trips,
  the temperature setting, calendar hints, location, local item IDs.
- **Uploaded when you post:** the pieces in that post, the collage, the caption, your profile. Images are also
  processed by an automated check; if that check is a third-party AI service, the app asks first.
- **New data the network holds:** who you follow, what you liked and saved, reports and blocks.
- **Delete:** any post at once; the account and everything it posted from Settings, including images and sessions.
  Reports and their evidence are kept as long as the law requires.
- **To update before the first upload:** `site/privacy.html`, `docs/APP_PRIVACY.md`, the privacy manifest and App
  Store labels, the age-rating answers, and new Terms and Community Guidelines pages.

## 5. Safety and moderation

App Store guideline 1.2 applies from the first upload, including in an invite-only beta.

| Requirement | How |
|---|---|
| Filter before publishing | Text (handles, names, bios, captions) through a blocklist and a classifier; links against the shop list. Every image (avatars and cutouts too) through an automated check. Uncertain, or the check is down: held, not published. |
| Report | On every post and profile in the app, and by email for people without an account. Lands in a review queue with a snapshot. |
| Timely response | An operator page (owner and backup only, access logged) to remove, suspend and answer appeals. Target: 24 hours. A **publishing pause** switch. |
| Block | Enforced on the server (section 3). |
| Contact | A private address on the site and in the app (today's site only links to public GitHub issues). |
| Terms | Agreed at sign-up, zero tolerance for abusive content. |

**Why someone has to moderate at all.** Once FitMe hosts what people post, the owner is responsible for it:
Apple requires reports to be answered promptly and removes apps that don't; the law sets deadlines for removing
some content (intimate images posted without consent) and requires reporting other content (child sexual abuse
material); and the automated checks will sometimes be wrong in both directions. That work is small at invite-only
size (minutes a week), but it can't wait two weeks while the owner is on a trip.

**So coverage is automatic first, a person second:**
- A reported post is **hidden at once** until someone reviews it.
- If a report waits longer than 24 hours, **publishing pauses for everyone** until the queue is cleared.
- With those two in place, the owner alone can run the invite-only stage (S3).
- A **named backup person** who can use the operator page is required before public profiles open (S4).

**Gates before the first invite-only upload (S3):**
- The two automatic safeguards above, and a drill of report → remove → appeal, of a classifier outage, and of a
  backlog.
- **Launch countries chosen**, and for each: the age rules (an "I'm 18" tick alone doesn't settle underage use), the
  duty to report child sexual abuse material and preserve evidence, removal of nonconsensual intimate imagery within
  the legal deadline (Apple has required this explicitly since October 2026), and copyright notice and
  counter-notice.
- **Image rights:** "Find online" can replace an item's image with the shop's photo. Posts use the user's own cutout,
  or a color swatch when the image isn't known to be theirs. The app records where each image came from, starting
  now; for items cataloged earlier the composer asks.
- **The Claude proxy** takes no social traffic. Moderation checks get their own key and budget.

**Worn photos** show faces, bodies and sometimes other people. They ship last (S6), after moderation has handled
collage posts, with a stricter check and consent for anyone else in the photo.

## 6. Architecture

```
iOS app ──(Sign in with Apple → FitMe session; App Attest on writes)──▶ social Worker ──▶ D1 (data)
   │                                                                        │──▶ R2 (images, private)
   │                                                                        │──▶ Queues (image checks, deletions)
   └── FitEngine on the phone: LookMatcher, ClosetAnalyzer                  └──▶ Durable Objects (rate limits)
Web (S4): <domain>/f/<id>, /u/<handle>  ◀── the same Worker renders public pages
```

- **A new Worker, `server/social`,** separate from `server/claude-proxy`, with staging and production isolated as in
  `RELEASE_PROCESS.md`. TypeScript and Vitest, like the proxy. Cloudflare because the project already runs there;
  Supabase is the fallback if sign-in and access rules cost too much to build by hand.
- **Sign-in and sessions:**
  - The Worker verifies Apple's identity token (signature, issuer, audience, expiry, a single-use nonce), exchanges
    the authorization code, and keeps Apple's refresh token encrypted so the account can be revoked on deletion.
  - FitMe's own session: a short-lived access token and a refresh token that rotates on use; a reused refresh token
    ends the session. Logout, suspension and deletion end every session.
  - App Attest stays a device signal on writes. Who you are and what you may see come from the session.
- **Data (D1):** `users`, `sessions`, `follows` (with pending), `posts`, `post_pieces`, `media`, `likes`, `saves`,
  `blocks`, `reports`, `moderation_events`.
- **Images:** an upload is tied to its owner and a draft post, limited in bytes and pixels, and lands in quarantine.
  A queue job checks it, strips metadata, re-encodes and makes sizes; only then can the post publish. Private images
  are authorised on every read. Jobs are safe to retry and can't republish something deleted.
- **Feed:** newest-first with cursor paging. Load-test the queries on D1 before opening public profiles.
- **iOS:** `Features/Social/` and `Services/Social/` (a `SocialClient` protocol with a fake for tests and previews,
  sessions in the Keychain). Network DTOs stay separate from SwiftData models. Navigation: **Today · Feed · Closet ·
  Trips · You**, with Saved and Settings under You (to confirm with a mockup).
- **Running cost (Codex's estimate, infrastructure only):** about $0–5, $5 and $25–40 a month at 100, 10,000 and
  100,000 monthly users. Image checks and moderation time are extra and need their own budget.

## 7. Milestones

Each ships to TestFlight and is useful alone. Sizes are relative.

| # | Milestone | What ships | Server | Size |
|---|---|---|---|---|
| **S1** | **Make it mine** | `LookMatcher`; **send a fit to a friend** as a file through Messages or AirDrop, which opens in their FitMe with Make it mine and the links; a **Looks** screen that keeps received looks, with a handful from the owner so it isn't empty on day one; share a fit as an image. Feedback collected by hand. | None | M |
| **S2** | **Accounts and audience** | Sign in with Apple, sessions, profiles (public / private), follow and requests, block, delete account. No posting yet. Every row of "who sees what" tested. | New Worker, D1 | M |
| **S3** | **Posting, invite-only** | The composer (collage, preview, audience), Following feed, like, save, report, the image pipeline and checks, the operator page, the publishing pause. Updated privacy, terms, guidelines. | R2, Queues | L |
| **S4** | **Public and discovery** | The domain, web pages and links that open the app; Explore; search by piece and "How do people wear this?"; Piece posts; "you can make 3 of 4" labels; the gap count if it tested well. | Domain | L |
| **S5** | **Capsules** | Capsule posts. **Pack my trip like this:** the viewer's own trip (dates, weather, occasions, luggage) with the capsule's matched pieces offered as "bringing for sure" to edit, and uncovered, too-cold and repeat warnings shown as usual. | None new | M |
| **S6** | **Worn photos** | The optional photo on a fit, with the stricter check and consent step. | Stricter checks | M |

**Checks before moving on:**
- **After S1** (20 testers, two weeks): at least 5 save or wear a second remade look, and at least 5 send a fit to
  someone unprompted. If not, fix Make it mine before building the network around it.
- **Before S3 opens:** the gates in section 5.
- **After S3** (four weeks): at least 5 people post weekly without being asked, recipients keep remaking, and
  moderation takes under two hours a week.
- **Before S4:** feed queries load-tested; the image-check budget confirmed.

**Parallel work once S1 is agreed:** `LookMatcher` (`Packages/FitEngine`), the Worker scaffold with sign-in
(`server/social`), and the legal pages (`site/`) touch different files and can run as separate sessions. The iOS
screens depend on the first two.

## 8. Not in this epic

Comments (an option for a second version), direct messages, video, affiliate links and creator tools, resale or swapping, syncing or backing up the
closet, Android, feeds ranked by popularity or by closet, and anything social through the Claude proxy.

## 9. Open questions for the owner

Answered 2026-12-03: comments (not now), seed looks (a few, not a requirement). Still open:

1. **Launch countries and minimum age:** which countries first, and 18+ (recommended) or younger?
2. **Backup moderator:** who? Needed before public profiles open (S4), not before.
3. **Navigation:** Feed as a main tab with Saved and Settings under "You" (recommended), or keep today's five tabs?
4. **Budget:** a monthly ceiling for hosting and image checks.
5. **Name and domain:** a domain is needed by S4. Under the FitForMe name, or a new name for the network?

## 10. Owner tasks no agent can do

- Buy a domain and point it at Cloudflare.
- Enable Sign in with Apple and Associated Domains for both bundle IDs; create the Sign in with Apple key.
- Create the D1 databases, R2 buckets and queues (staging and production) and set their secrets.
- Approve the Terms, Community Guidelines and privacy changes; set up a private contact address.
- Register for the reporting channels the illegal-content procedure needs; choose the image-check provider.
- Update the App Store privacy labels and age rating; give App Review a test account for the network.
