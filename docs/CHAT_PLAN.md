# Stylist chat: plan

Nadav's request (2026-12-04): "Chatbot to build an outfit, and to consult about outfits I am wearing by sending a
pic."

This is the plan the builder works from. Status and what was verified are in [HANDOFF.md](HANDOFF.md); decisions
are in [DECISIONS.md](DECISIONS.md).

## What it is

A conversation with a stylist that knows your closet.

- **Build an outfit:** "Something for a dinner tonight, around my olive jacket." The reply is a few sentences and
  up to three outfits made of your own pieces, shown as the same cards as everywhere else: Wear this, Save, See
  pieces.
- **Consult on what you're wearing:** attach a photo of yourself. The reply says what works and what to change,
  and can show a better version from your closet.

Opened from Today (a button in the top bar). One conversation, kept on the phone, with "New chat" to clear it.

## How a turn works

One request to Claude per message you send. No streaming, no tools: the reply is structured JSON, like the
stylist's picks and the bag check.

```
you type (and maybe attach a photo)
  -> ChatModel stores your message, shows "thinking"
  -> StylistChat builds the request:
       system:   who the stylist is, the rules, your closet (each piece with a number), the weather if known, the
                 taste you stated, today's date
       messages: up to 10 earlier exchanges (you, then the stylist) and your new message; its photo, if it has one
       schema:   { reply, photo, outfits: [{ pieces: [number], occasion, why }] }   (the same for every closet)
  -> proxy (feature "chat") -> Claude
  -> decode: numbers back to pieces; outfits that don't hold together are dropped
  -> ChatModel stores the reply; the screen shows the text and the outfit cards
```

### What Claude is told

- **The closet**, one line per piece that is available and can be styled (`isAvailable && category.isStyled`): a
  number and `ClaudeStylist.describe(item)`, which the stylist's picks already use. Numbers are positions in this
  request only. At most 200 pieces are listed; past that the line says how many more there are.
- **Today:** the date, and the weather if FitMe has it (feels-like now, the day's range, rain). If not, nothing is
  said and the stylist asks when it matters.
- **Your taste:** loved and avoided colors, styles, fit leaning, and how you feel the temperature, in a line or
  two.
- **The rules** an outfit must meet, in words: a top and a bottom or a one-piece; exactly one pair of shoes; at
  most one mid layer and one jacket or coat; extras (bag, belt, hat, scarf, watch, jewelry) optional, at most one
  of each kind; a suit jacket only with its own trousers; no bulky top under a layer; not three denim pieces.
- **How to speak:** short, plain, specific to the pieces. About a photo: talk about the clothes (color, fit,
  proportion, dress code), never about the person's body or looks. If several people are in it, the one most in
  view; if that's unclear, ask which. Suggest changes from the closet first; if the closet lacks something, say so
  in words.

### The history

- **Whole exchanges only:** up to the 10 most recent pairs (your message, the stylist's reply), then your new
  message. So the first and the last message are always yours. If that is over the text budget, the oldest pairs
  go first.
- **The stylist's earlier turns go back as text:** its reply, then each outfit it showed by the names its pieces
  had then (kept with the message; the closet may have changed since).
- **A photo is sent with the message it's attached to, and not with later ones.** In later turns that message
  reads as its text plus "[Photo: …]" with the stylist's own one-line description of the clothes in it, which the
  reply carries in its `photo` field. So a follow-up ("and with a hat?") still has something to go on, and no
  later message carries or pays for the photo. Retry of a failed message sends the same message, photo included.
- **One message at a time:** while a message is waiting for its reply, or failed, nothing else can be sent. Retry
  sends the same message again; it isn't added twice.

### The photo

- Prepared like a wear photo but smaller: upright, 1024 pixels on its long edge, JPEG, re-encoded lower if it is
  over 700 KB.
- Stored with the message (external storage) so the conversation shows it.

### What comes back

- `reply`: text, shown as the stylist's message.
- `photo`: one line on the clothes in the photo just sent; empty when there was none. Stored, shown nowhere.
- `outfits`: up to three. For each, the pieces by number, an `occasion` (one of FitMe's), and one line of why.
  The schema can't cap the list, forbid repeats or check a number exists, so the decoder does:
  - more than three: the first three
  - a number that isn't in this request's closet, or one piece twice: that outfit is dropped
  - two outfits with the same clothes and shoes (`Outfit.id`): the second is dropped
  - more than one extra of a kind: the first is kept
  - an outfit that doesn't hold together is dropped, not repaired. "Holds together" is the engine's
    (`Rules.compositionViolations`, new): the rules above, which are true on any day. The weather and
    dress-code-for-the-occasion rules are **not** applied: the outfit may be for another day or place than today.
- **No rating badge** on a chat card. "Great match" is the engine's score for today's weather and Today's plan; a
  chat outfit may be for tomorrow's dinner. The card shows the stylist's line instead.
- A refusal, a cut-off answer or unreadable JSON is an error. Each use is counted by the proxy once Claude
  answers, so the screen offers Retry only where it can help (busy, no connection, unreadable answer), and says
  plainly when it can't (the month's messages are used, Claude is off, the stylist declined).

### An outfit shown earlier

Stored with the message: its item ids, the names they had, the occasion and the line of why. The card is rebuilt
from the closet as it is now. If a piece has since been deleted or sent to the laundry, the card is replaced by a
line saying the outfit used pieces that aren't available now. Wear this and Save use the card's occasion, and
taking a wear back acts on that exact wear, as on Today.

## Why not "the engine generates, Claude judges" here

Everywhere else the engine makes the candidates and Claude only picks among them. A chat request ("around my olive
jacket, for a gallery opening, not too dressy") doesn't map onto the generator's inputs without a second Claude
call to parse it. So here Claude composes from the closet and the engine checks that the outfit holds together.
Later, if chat outfits turn out worse than Today's: let Claude ask the engine for candidates.

## Privacy and cost

- A photo you attach in the chat **is sent to Claude** (through FitMe's proxy, like clothing photos), with that
  message only. This is new: until now only photos of clothes were sent, and the permission screen says "No photos" about the stylist.
- **So the chat asks for its own permission**, once, the first time it's opened, also from people who already
  allowed Claude: what you write, your closet's descriptions and any photo you attach go to Claude. It is kept
  apart from the first permission (`chatConsent`), and both must be on to send. Turning Claude off in Settings
  stops the chat; the conversation stays on the phone.
- The first-launch screen, Settings, the privacy policy and `APP_PRIVACY.md` are updated to match.
- Photos kept with a wear ("Add a photo of you") are still never sent anywhere. The chat doesn't read them, and
  its photo picker has its own wording ("This photo is sent to Claude to answer you").
- The chat is stored only on the phone, in its backups like the closet. "New chat" deletes FitMe's copy of it and
  of its photos.
- Cost: every message sends the closet again (about 8–10 thousand tokens for 100 pieces) and up to 10 earlier
  exchanges. No prompt caching in v1. The proxy gives each verified install a monthly number of chat messages.

### Known limits of the proxy, not changed by this work

- The app writes the prompt and the proxy checks its shape, as for every feature; a genuine install could send its
  own prompt within the chat's limits and allowance.
- The daily cap counts tokens after each answer, so requests in flight at once can overshoot it.
- On staging, an install without App Attest (the Simulator) is counted by an id it supplies.

## The pieces

### Proxy (`server/claude-proxy`)

- A fourth feature, `chat`, with its own monthly allowance in `wrangler.toml` (staging 150, Simulator 30,
  production 100).
- `validateRequest` for `chat`:
  - an odd number of messages, 1 to 21, alternating, first and last from the user
  - the stylist's turns: text only
  - the user's turns: text and base64 JPEG; **at most one image in the whole request, in the last message**, of at
    most 1,000,000 base64 characters
  - `system` up to 40,000 characters; the messages' text together up to 40,000
  - `max_tokens` at most 4,000; effort low or medium; a JSON schema output, as now
- The other features keep their rules: exactly one message, and their own limits.
- A feature missing from the allowance settings, or with a value that isn't a whole number, gets 0 uses, not
  unlimited. For both the attested and the unattested allowance.

### App

| Piece | Where | What |
|---|---|---|
| `Rules.compositionViolations` | `Packages/FitEngine` | the rules an outfit must meet on any day |
| `ClaudeFeature.chat` | `Services/Claude/ClaudeAccess.swift` | names the feature to the proxy |
| multi-turn request | `Services/Claude/ClaudeClient.swift` | a structured request with earlier turns |
| `StylistChat` | `Services/Stylist/StylistChat.swift` | protocol; `ClaudeStylistChat` builds the request and decodes the reply; a preview fake |
| chat permission | `Services/Privacy/AIConsent.swift` | `chatConsent`, apart from the first permission |
| `ChatMessage` | `Models/ChatMessage.swift` | SwiftData: who, order, text, photo, the photo's description, outfits (JSON) |
| `ChatModel` | `Features/Chat/ChatModel.swift` | asks permission, sends, stores, retries, clears |
| `ChatView` | `Features/Chat/ChatView.swift` | messages, outfit cards, the input bar with a photo button |
| entry | `Features/Today/TodayView.swift` | a "Stylist chat" button in Today's top bar |
| wording | `AIConsentView`, Settings | says chat photos and messages go to Claude |

- Outfit cards in the chat are `OutfitCard` with the stylist's line as its reason and no rating badge: Wear this,
  Save and See pieces work as on Today, through `FeedbackRecorder`.
- The photo source (camera or library) is the one `WearPhotoButton` uses, pulled out so both share it; each keeps
  its own wording and storage.
- Messages have a stable order and belong to a conversation number; "New chat" raises it, so a reply or a photo
  that arrives late for a cleared conversation is dropped.
- A reply still waited for when the app closed: on the next launch the message shows as not sent, with Retry.
- Claude off, the chat's permission not given, not available, or the month's messages used: the chat says so in
  its own words (not "tag by hand"), with the way to turn it on. Until the proxy knows the `chat` feature it
  answers "Unknown feature"; the chat then says it isn't available yet.
- It works with a developer's own key too (Debug without a proxy), with no allowance.

## Order of work

1. **Round 1, no screen:** the engine's rule, the proxy, the client, `StylistChat` and their tests.
2. **Round 2:** the chat permission, `ChatMessage`, `ChatModel`, `ChatView`, the entry on Today, the wording, and
   their tests.
3. The planner: privacy policy, `APP_PRIVACY.md`, docs. Nadav: the proxy deploy (staging to try it on FitMe β,
   production with a release).

## Not in this version

- Streaming replies.
- Several conversations, or search in them.
- Logging a photographed outfit as worn, or recognizing which closet pieces are in a photo.
- Asking about a piece from its detail screen, or about a wear's photo.
- Prompt caching.
- A server-owned prompt, or reserving the daily budget before a request is sent.

## Codex on this plan (2026-12-04)

Before anything was built. Taken: the chat's own permission (people who allowed Claude were told "No photos"); a
missing allowance counting as 0; the history rule (an even window couldn't start and end with the user); a photo
sent once, with the stylist's description standing in for it afterwards; a fixed schema with numbers instead of an
enum that changes with every closet; the decoder's rules; engine rules that hold on any day, and no rating badge;
what is stored for an outfit shown earlier; the order and conversation number of messages; errors that say whether
Retry can help. Not taken, and listed under "Known limits of the proxy": a server-owned prompt, reserving the
daily budget up front, and binding the feature name into the signed request.

## Reviews of the code (2026-12-04)

Each round was read line by line by the planner and reviewed by Codex; confirmed findings went back to the builder.

- **Round 1:** 12 fixed. Among them: the closet could push the prompt past the proxy's cap (now budgeted by
  characters); empty turns, unchecked nested fields and unverified image data passed the proxy for chat (strict
  now); two tests that couldn't be trusted.
- **After round 2, in the Simulator:** the conversation's scrolling broke when a reply arrived. Fixed: a plain
  stack, the input bar under the scroll view, and one trigger that goes to the end.
- **Round 2:** 18 fixed. Among them: reopening the chat while a reply was on its way made a second model (one
  owner now); Send during a photo swap sent the old photo; the typed text was lost if storing failed; Retry was
  offered where it can't help; "sent once" was untrue for Retry (the words changed); the camera permission text
  contradicted the chat.
- **Final pass:** 5 fixed. "New chat" now cancels the turn on its way, and a cancelled request is never posted;
  a photo still being prepared can be cancelled; Retry is hidden only where a different message is needed (a
  refusal, a message too long); a failed delete says so; one test no longer leaves a task suspended.
- **Follow-up (Hebrew on the right, shorter words, why an answer couldn't be read):** Codex on the plan changed
  three things (the frame inside the direction override; Unicode bidi classes, not script ranges; logs built from
  safe fields and marked public). Its review of the code: 5 points, 4 taken. The largest changed the rule itself,
  from the first strong character to the dominant direction, so an English line that starts with a Hebrew piece
  name stays on the left, on Today's picks too. Also: stop reasons logged by allowlist, the prompt told that a
  photo-only message's words are FitMe's, and the demo answering in Hebrew only to Hebrew. A second pass found
  one more point, declined below.
- **After Nadav's first try on his phone (keyboard, unasked outfits, an assumed layer):** Codex on the plan added
  that an answer taller than the screen should open at its start, which became part of the fix. Its review of
  the code: 6 points, 4 taken (growth of the room stops meaning "still opening" at the first touch, not only at
  the first shrink; "other outfits", not "other options"; two tests that couldn't fail for the reason they
  named). Declined below: the two about focus and the order of an answer and the keyboard.
- **Declined, with why:**
  - keeping an answer's start in view when the keyboard opens right after it arrived: tapping the field goes to
    the end by design, and the order is rare
  - keeping the keyboard up when storing a message fails: the failure line shows, and the field is one tap away
  - direction per paragraph or by Unicode isolates: one block of text gets one side
  - making the card's direction opt-in for the chat: the dominant-direction rule leaves English lines alone
  - the demo stylist telling Hebrew letters from Hebrew punctuation: it is a canned answer for screenshots
  - a suit jacket over a one-piece as a split suit: the chat uses the engine's rule as it is
  - re-checking both permissions at the instant of posting: the gap is the fraction of a second the phone takes to
    sign, and the switch is two screens away
  - matching a card's wear by occasion: Today and Saved treat an outfit worn today as worn whatever it was for
  - holding the scroll position when a reply arrives, or the keyboard opens, while reading older messages: later,
    if it bothers in use
  - a separate chat store for the screenshot stage: it already shares the closet's store with a normal launch
