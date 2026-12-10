// Routes and rules, with storage and Anthropic injected (see worker.ts for the real ones, the tests for fakes).
//
//   GET  /v1/attest/challenge  -> { challenge }               a fresh, signed challenge
//   POST /v1/attest            { keyId, attestation, challenge } -> 204   registers a device's key
//   POST /v1/messages          Messages API body; headers name the feature and prove the device -> Claude's reply
//   POST /v1/studio            { image, background, category?, name?, neckline?, check?, attempt? }; headers prove
//                              the device -> { image, mime_type }: the piece redrawn as a studio photo by Google's
//                              model; with check, also { verdict: { same, problems } }, or { verdict: null, judge:
//                              "unavailable" }. With attempt (a UUID per try), a drawing the phone didn't confirm is
//                              held for a while, and the same attempt again returns it without drawing or counting.
//   POST /v1/studio/received   { attempt }; headers prove the device -> 200: the phone has the attempt's drawing
//   POST /v1/studio            { judgeOnly: true, image, drawing, category? } (Staging only) -> { verdict, judge? }:
//                              an earlier drawing judged again, nothing drawn
//
// Errors use the Messages API's error shape, { type: "error", error: { type, message } }, so the app decodes them
// the same way as Anthropic's.
import type { AttestEnvironment, AttestedKey } from "./attest";
import { base64ToBytes } from "./attest";
import {
  heldMissWindowMs,
  holdKey,
  isAttempt,
  maxHeldBytes,
  receiptWaitMs,
  studioDeadlineMs,
  studioDigest,
  type StudioHold,
} from "./attempt";
import { checkChallenge, makeChallenge } from "./challenge";
import { dayOf, type Allowance } from "./ledger";
import { judgeRequest, readVerdict, type JudgeProblem, type Verdict } from "./judge";
import {
  isJudgeOnly,
  validateJudgeOnly,
  validateStudio,
  type Category,
  type GoogleReply,
  type Neckline,
  type StudioBackground,
  type StudioRequest,
} from "./studio";
import { usageOf, type ModelUsage, type TotalsEvent } from "./totals";
import { isClaudeFeature, validateRequest, type Feature } from "./validate";

export interface Config {
  appIds: string[];
  attestEnvironments: AttestEnvironment[];
  allowedModels: string[];
  allowance: Allowance;
  /** Staging only: devices without App Attest (the Simulator) may call with an install ID, at this allowance. */
  unattestedAllowance: Allowance | null;
  dailyTokenCap: number;
  paused: boolean;
  challengeSecret: string;
  /** Largest request body accepted, in bytes. */
  maxBodyBytes: number;
  /** Studio photos drawn per day across every device. */
  dailyImageCap: number;
  /** Largest studio request body accepted, in bytes: one photo of about 1024 pixels on its long side. */
  maxStudioBytes: number;
}

export type DeviceVerdict =
  | { ok: true; remaining: number }
  | { ok: false; status: number; type: string; message: string };

/** How a request proves its device: an App Attest assertion over the body, or (Staging) an install ID. */
export type Proof =
  | { kind: "assertion"; assertion: string; clientData: Uint8Array; appIds: string[] }
  | { kind: "install" };

/** What a studio attempt's marker says to do (see `DeviceRules.beginStudio`). */
export type StudioStart =
  | Extract<DeviceVerdict, { ok: false }>
  /** No marker: the use is taken and the marker is this request's `claim`. */
  | { ok: true; start: "draw"; remaining: number; claim: string }
  /** No marker, and drawing is stopped (paused, or past the day's token cap): nothing taken. */
  | { ok: true; start: "stopped" }
  /** Drawn and not confirmed: in the hold, under the marker's `claim`. */
  | { ok: true; start: "held"; claim: string; heldAt: number }
  | { ok: true; start: "in_progress" | "gone" | "mismatch" };

/** One device's ledger. Each call is atomic for that device, but `awaitReceipt`, which only waits. */
export interface DeviceLedger {
  register(key: AttestedKey): Promise<boolean>;
  authorize(assertion: string, clientData: Uint8Array, feature: Feature, appIds: string[]): Promise<DeviceVerdict>;
  authorizeUnattested(feature: Feature): Promise<DeviceVerdict>;
  returnUse(feature: Feature): Promise<void>;
  beginStudio(proof: Proof, attempt: string, digest: string, mayDraw: boolean): Promise<StudioStart>;
  abandonStudio(attempt: string, claim: string): Promise<boolean>;
  settleStudio(attempt: string, claim: string, from: "drawing" | "held", to: "held" | "done"): Promise<boolean>;
  receiveStudio(
    proof: Proof,
    attempt: string,
  ): Promise<{ ok: true; wasHeld: boolean } | Extract<DeviceVerdict, { ok: false }>>;
  awaitReceipt(attempt: string, ms: number): Promise<boolean>;
  /**
   * Notes that the device used the AI on `day`: "new" the first time ever, "returning" the first time that day, null
   * when it was seen that day already.
   */
  markSeen(day: string): Promise<"new" | "returning" | null>;
}

/** What studio attempts need beyond the ledger. */
export interface AttemptDependencies {
  hold: StudioHold;
  /** How long a held drawing is kept (`STUDIO_HOLD_HOURS`). */
  holdHours: number;
  /** Keeps work running after the reply (`ctx.waitUntil`). */
  waitUntil(work: Promise<unknown>): void;
}

export interface Dependencies {
  config: Config;
  device(name: string): DeviceLedger;
  underDailyCap(): Promise<boolean>;
  addTokens(tokens: number): Promise<void>;
  verifyAttestation(keyId: string, attestation: Uint8Array, challenge: Uint8Array): Promise<AttestedKey>;
  /** Calls the Messages API; resolves to the status and JSON body to pass back. */
  callClaude(body: Record<string, unknown>): Promise<{ status: number; body: unknown; tokens: number }>;
  /** Takes one of today's studio photos from the budget across every device: the day it counts against, or null
   * when it's spent. */
  takeDailyImage(): Promise<string | null>;
  /** Gives one back to the day it was taken from. */
  returnDailyImage(day: string): Promise<void>;
  /**
   * Asks Google's image model for the studio photo. Resolves to the image, or to why Google answered without one (an
   * error status, or a reply with no image). Rejects when Google can't be reached or doesn't answer in time.
   */
  callStudio(request: StudioRequest): Promise<GoogleReply>;
  /**
   * Calls the Messages API once, with no retry, giving up after `timeoutMs`: the studio judge. Resolves to Claude's
   * reply and the tokens it used; rejects on any failure.
   */
  callJudge(body: Record<string, unknown>, timeoutMs: number): Promise<{ message: unknown; tokens: number }>;
  /** Milliseconds, for the studio deadline. */
  now(): number;
  /** Absent in fakes that test something else: an attempt is then ignored, and the receipt route not found. */
  attempts?: AttemptDependencies;
  /** The daily totals (see totals.ts). Absent in fakes that test something else: nothing is counted. */
  totals?: { count(day: string, events: TotalsEvent[]): Promise<void> };
}

/**
 * The app waits 90 s for a studio photo. Google gets 60 of them; the judge gets what's left of 85, at most 25, and
 * isn't started with less than 3.
 */
const judgeTimeoutMs = 25_000;
const shortestJudgeMs = 3_000;
/** A judge-only body may be this many times the studio limit: it holds two images. */
const judgeOnlyBytesFactor = 2;
/**
 * Tokens counted toward the day's cap when the judge's call throws (a timeout, a dropped connection): Claude may have
 * read both images by then. Sized from a typical judge call, about 3,450 tokens (the 2026-12-05 runs). Kept apart from
 * measured tokens: never reported as what a call used.
 */
export const judgeTokensIfFailed = 3_500;

export async function handle(request: Request, deps: Dependencies): Promise<Response> {
  const url = new URL(request.url);
  if (request.method === "GET" && url.pathname === "/v1/attest/challenge") {
    return Response.json({ challenge: await makeChallenge(deps.config.challengeSecret) });
  }
  if (request.method === "POST" && url.pathname === "/v1/attest") return attest(request, deps);
  if (request.method === "POST" && url.pathname === "/v1/messages") return messages(request, deps);
  if (request.method === "POST" && url.pathname === "/v1/studio") return studio(request, deps);
  if (request.method === "POST" && url.pathname === "/v1/studio/received") return received(request, deps);
  return error(404, "not_found_error", "No such endpoint.");
}

async function attest(request: Request, deps: Dependencies): Promise<Response> {
  const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
  const { keyId, attestation, challenge } = body ?? {};
  if (typeof keyId !== "string" || typeof attestation !== "string" || typeof challenge !== "string") {
    return error(400, "invalid_request_error", "keyId, attestation and challenge are required.");
  }
  const fresh = await checkChallenge(deps.config.challengeSecret, challenge);
  if (!fresh) return error(401, "attestation_failed", "The challenge expired. Ask for a new one.");
  let key: AttestedKey;
  try {
    key = await deps.verifyAttestation(keyId, base64ToBytes(attestation), fresh);
  } catch (cause) {
    return error(401, "attestation_failed", `Attestation rejected: ${(cause as Error).message}.`);
  }
  if (!(await deps.device(`key:${keyId}`).register(key))) {
    return error(409, "attestation_failed", "This key is already registered.");
  }
  return new Response(null, { status: 204 });
}

async function messages(request: Request, deps: Dependencies): Promise<Response> {
  const { config } = deps;
  // Decided once, so the request's counts can't be split across midnight.
  const day = today(deps);
  if (config.paused) return error(503, "ai_paused", "FitMe's AI features are paused for now.");

  const feature = request.headers.get("x-fitme-feature");
  if (!isClaudeFeature(feature)) return error(400, "invalid_request_error", "Unknown feature.");
  const bytes = new Uint8Array(await request.arrayBuffer());
  if (bytes.length > config.maxBodyBytes) return error(413, "request_too_large", "The request is too large.");
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return error(400, "invalid_request_error", "The body isn't JSON.");
  }
  const checked = validateRequest(parsed, feature, config.allowedModels);
  if (!checked.ok) return error(400, "invalid_request_error", `Not allowed: ${checked.reason}.`);

  const verdict = await authorize(request, bytes, feature, deps);
  if (!verdict.ledger) return verdict.response;
  if (!(await deps.underDailyCap())) {
    await verdict.ledger.returnUse(feature);
    return error(503, "daily_cap", "FitMe's AI is at capacity for today. Try again tomorrow.");
  }

  const reply = await deps.callClaude(checked.body).catch(() => null);
  if (!reply) {
    await verdict.ledger.returnUse(feature);
    return error(502, "api_error", "Couldn't reach Claude.");
  }
  const givenBack = reply.status >= 500 || reply.status === 429;
  if (givenBack) await verdict.ledger.returnUse(feature);
  if (reply.tokens > 0) await deps.addTokens(reply.tokens);
  // A use given back isn't a request served; the tokens a reply reports were used either way.
  const served: TotalsEvent[] = givenBack ? [] : [{ kind: "request", feature }];
  await count(deps, day, [...served, ...tokens(feature, usageOf(reply.body))], verdict.ledger);
  return Response.json(reply.body, {
    status: reply.status,
    headers: { "x-fitme-remaining": String(verdict.remaining) },
  });
}

/** Why the judge gave no verdict, as a fixed code for the log. */
type JudgeUnavailable = "no_request" | "daily_cap" | "no_time_left" | "no_verdict" | "failed_or_timed_out";

/** How a studio request ended, with what that ending alone has to say. */
type StudioOutcome =
  | { outcome: "paused" | "too_large" | "invalid" | "not_found" | "token_cap" | "image_cap" | "drawn" | "same" }
  /** With an attempt: served from the hold, still being drawn, gone, or the same attempt for another drawing. */
  | { outcome: "held" | "in_progress" | "gone" | "mismatch" }
  /** The handler threw (storage, say) before the request had an outcome. */
  | { outcome: "error" }
  | { outcome: "refused"; status: number; type: string }
  | { outcome: "google_failed"; google: "threw" | "no_image" }
  | { outcome: "google_failed"; google: "http"; google_status: number }
  | { outcome: "different"; problems: JudgeProblem[] }
  | { outcome: "judge_unavailable"; judge_why: JudgeUnavailable };

/** What the request asked for, once validated, and what was measured on the way. */
interface StudioDetails {
  category?: Category;
  background?: StudioBackground;
  neckline?: Neckline;
  /** Only whether there was one: the name is free text the owner types. */
  has_name?: boolean;
  google_ms?: number;
  judge_ms?: number;
  judge_tokens?: number;
  /** Counted toward the day's cap when the judge's call failed; never what a call used. */
  judge_tokens_estimated?: number;
}

/**
 * The one record logged per studio request, for Workers Logs, which indexes its fields. Built only from fixed codes
 * and values the proxy checked itself: never the photo, the drawing, the name, a header, a validation reason or an
 * exception's text, any of which can carry what the request sent.
 */
type StudioRecord = { event: "studio" | "studio_judge_only"; total_ms: number } & StudioOutcome & StudioDetails;

/** `drawing`: the body of a reply with a drawing in it, to hold when the phone doesn't confirm it. */
type StudioResult = { response: Response; record: Omit<StudioRecord, "total_ms">; drawing?: string };

/** The record so far, logged as it stands if the handler throws. */
type StudioNote = { record: StudioResult["record"] };

function ended(
  response: Response,
  record: StudioOutcome & StudioDetails,
  event: StudioRecord["event"] = "studio",
): StudioResult {
  return { response, record: { event, ...record } };
}

/**
 * One studio photo. The device's monthly use and one of today's images are taken before Google is asked, and both
 * are given back when no image comes of it. With `check`, Claude then judges the drawing (see judge.ts); the use and
 * the image stay taken whatever the judge says, since Google has drawn. Each request logs one `StudioRecord`.
 */
async function studio(request: Request, deps: Dependencies): Promise<Response> {
  const started = deps.now();
  const note: StudioNote = { record: { event: "studio", outcome: "error" } };
  try {
    const { response, record } = await studioResult(request, deps, started, note);
    note.record = record;
    return response;
  } finally {
    // Logged whether the handler returned or threw, and the error rethrown unchanged. An object, not a line of text:
    // Workers Logs keeps its fields apart, to count outcomes by.
    console.log({ ...note.record, total_ms: deps.now() - started });
  }
}

async function studioResult(
  request: Request,
  deps: Dependencies,
  started: number,
  note: StudioNote,
): Promise<StudioResult> {
  const { config } = deps;
  const day = today(deps);
  const paused = () =>
    ended(error(503, "ai_paused", "FitMe's AI features are paused for now."), { outcome: "paused" });
  // Paused stops every drawing, but not the pickup of one already drawn, which only the body can tell.
  if (config.paused && !deps.attempts) return paused();

  const bytes = new Uint8Array(await request.arrayBuffer());
  if (config.paused && !hasAttempt(bytes, config)) return paused();
  const tooLarge = () => ended(error(413, "request_too_large", "The photo is too large."), { outcome: "too_large" });
  // A judge-only body carries two images (the photo and its drawing); every other, one.
  if (bytes.length > judgeOnlyBytesFactor * config.maxStudioBytes) return tooLarge();
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return ended(error(400, "invalid_request_error", "The body isn't JSON."), { outcome: "invalid" });
  }
  if (isJudgeOnly(parsed)) return judgeOnly(request, bytes, parsed, deps, day);
  if (bytes.length > config.maxStudioBytes) return tooLarge();
  const checked = validateStudio(parsed, config.maxStudioBytes);
  if (!checked.ok) {
    return ended(error(400, "invalid_request_error", `Not allowed: ${checked.reason}.`), { outcome: "invalid" });
  }
  const about = describeStudio(checked.request);
  // A checked drawing is only kept with the judge's verdict: past today's token cap there would be none, so nothing
  // is drawn, and neither the device's use nor today's image is taken.
  const tokenCapped = checked.check && !(await deps.underDailyCap());
  if (checked.attempt && deps.attempts) {
    const attempt = { id: checked.attempt, tokenCapped, deps: deps.attempts, day };
    return attempted(request, bytes, checked, attempt, about, deps, started, note);
  }
  if (tokenCapped) {
    const response = error(503, "daily_cap", "FitMe's AI is at capacity for today. Try again tomorrow.");
    return ended(response, { outcome: "token_cap", ...about });
  }

  const verdict = await authorize(request, bytes, "studio", deps);
  if (!verdict.ledger) {
    return ended(verdict.response, { outcome: "refused", status: verdict.status, type: verdict.type, ...about });
  }
  const imageDay = await deps.takeDailyImage();
  if (!imageDay) {
    await verdict.ledger.returnUse("studio");
    const response = error(503, "daily_cap", "Studio photos are at capacity for today. Try again tomorrow.");
    return ended(response, { outcome: "image_cap", ...about });
  }
  const giveBack = () => verdict.ledger.returnUse("studio");
  const taken = { giveBack, remaining: verdict.remaining, day: imageDay, ledger: verdict.ledger, countDay: day };
  return draw(checked, taken, about, deps, started, note);
}

/** Whether a body, within the size limit, is a studio request with an attempt: perhaps the pickup of a drawing. */
function hasAttempt(bytes: Uint8Array, config: Config): boolean {
  if (bytes.length > config.maxStudioBytes) return false;
  try {
    const body: unknown = JSON.parse(new TextDecoder().decode(bytes));
    return !isJudgeOnly(body) && typeof body === "object" && body !== null && "attempt" in body;
  } catch {
    return false;
  }
}

/**
 * A studio request with an attempt. One serialized step in the device's ledger checks the proof and reads the
 * attempt's marker: a new attempt is drawn as any request (with the marker made with the use, and removed with it
 * when nothing is drawn); one drawn and held is served from the hold, at no cost and past every cap and the pause; any
 * other is refused. Google and the judge stay outside that step.
 */
async function attempted(
  request: Request,
  bytes: Uint8Array,
  checked: { request: StudioRequest; check: boolean },
  attempt: { id: string; tokenCapped: boolean; deps: AttemptDependencies; day: string },
  about: StudioDetails,
  deps: Dependencies,
  started: number,
  note: StudioNote,
): Promise<StudioResult> {
  const who = identify(request, bytes, deps);
  if (!who.ledger) return ended(who.response, { outcome: "refused", status: who.status, type: who.type, ...about });
  const stop: StudioResult | null = deps.config.paused
    ? ended(error(503, "ai_paused", "FitMe's AI features are paused for now."), { outcome: "paused" })
    : attempt.tokenCapped
      ? ended(error(503, "daily_cap", "FitMe's AI is at capacity for today. Try again tomorrow."), {
          outcome: "token_cap",
          ...about,
        })
      : null;
  const digest = await studioDigest(checked.request, checked.check);
  const start = await who.ledger.beginStudio(who.proof, attempt.id, digest, stop === null);
  if (!start.ok) {
    const response = error(start.status, start.type, start.message);
    return ended(response, { outcome: "refused", status: start.status, type: start.type, ...about });
  }
  switch (start.start) {
    case "stopped":
      return stop ?? ended(error(503, "api_error", "Couldn't make the studio photo."), { outcome: "error" });
    case "in_progress":
      return ended(error(409, "studio_in_progress", "This studio photo is still being made."), {
        outcome: "in_progress",
        ...about,
      });
    case "mismatch":
      return ended(error(409, "attempt_mismatch", "This attempt was for another photo."), {
        outcome: "mismatch",
        ...about,
      });
    case "gone":
      return gone(about);
    case "held":
      return pickUp(request, who, { ...attempt, claim: start.claim }, start.heldAt, about, deps);
    case "draw":
      break;
  }
  const { claim } = start;
  const giveBack = () => who.ledger.abandonStudio(attempt.id, claim);
  let day: string | null;
  try {
    day = await deps.takeDailyImage();
  } catch (cause) {
    // Nothing will be drawn: without this the attempt would stay "drawing", then "gone", with its use taken.
    await giveBack();
    throw cause;
  }
  if (!day) {
    await giveBack();
    const response = error(503, "daily_cap", "Studio photos are at capacity for today. Try again tomorrow.");
    return ended(response, { outcome: "image_cap", ...about });
  }
  const taken = { giveBack, remaining: start.remaining, day, ledger: who.ledger, countDay: attempt.day };
  const drawing = draw(checked, taken, about, deps, started, note);
  // Registered before Google is asked, so the drawing goes on if the phone disconnects meanwhile. Best effort only:
  // Google may take 60 s and the deadline is 85 s, and after a disconnect Cloudflare allows only 30 s more for all of
  // it. Nothing may depend on this work finishing; the attempt's marker then stays "drawing" and turns "gone".
  attempt.deps.waitUntil(
    drawing.then(
      async (result) => {
        if (result.drawing) await keepUnconfirmed(result.drawing, request.signal, who, { ...attempt, claim }, deps);
      },
      // The request's own record says how it failed.
      () => {},
    ),
  );
  return drawing;
}

function gone(about: StudioDetails): StudioResult {
  const response = error(410, "attempt_gone", "This studio photo can't be sent again. Make a new one.");
  return ended(response, { outcome: "gone", ...about });
}

type Identified = Extract<Identity, { ledger: DeviceLedger }>;
type HeldAttempt = { id: string; claim: string; deps: AttemptDependencies };

/**
 * After the reply with a drawing: waits for the phone's receipt, and without one (or with the phone already gone)
 * holds the reply so the same attempt can fetch it again. Logs one `studio_receipt` record; a failure here is
 * logged as `store_failed` and never changes the reply already sent.
 */
async function keepUnconfirmed(
  drawing: string,
  signal: AbortSignal,
  who: Identified,
  attempt: HeldAttempt,
  deps: Dependencies,
): Promise<void> {
  const waited = deps.now();
  const log = (outcome: "received" | "stored" | "too_large" | "store_failed") =>
    console.log({ event: "studio_receipt", outcome, wait_ms: deps.now() - waited });
  try {
    // A wait that fails (the device's object restarted) is no receipt: the drawing in hand is held all the same.
    const received = !signal.aborted && (await who.ledger.awaitReceipt(attempt.id, receiptWaitMs).catch(() => false));
    if (received) {
      await who.ledger.settleStudio(attempt.id, attempt.claim, "drawing", "done");
      return log("received");
    }
    if (new TextEncoder().encode(drawing).length > maxHeldBytes) {
      await who.ledger.settleStudio(attempt.id, attempt.claim, "drawing", "done");
      return log("too_large");
    }
    const key = await holdKey(who.name, attempt.id);
    await attempt.deps.hold.put(key, drawing, Math.max(60, attempt.deps.holdHours * 3600));
    if (!(await who.ledger.settleStudio(attempt.id, attempt.claim, "drawing", "held"))) {
      // The receipt came while the drawing was being stored: it isn't needed.
      await attempt.deps.hold.delete(key);
      return log("received");
    }
    log("stored");
  } catch {
    // Only that it failed: an exception's text could carry part of the request.
    log("store_failed");
  }
}

/** The same attempt again, drawn and held: served from the hold, then the phone's receipt awaited as after a drawing. */
async function pickUp(
  request: Request,
  who: Identified,
  attempt: HeldAttempt,
  heldAt: number,
  about: StudioDetails,
  deps: Dependencies,
): Promise<StudioResult> {
  const held = await attempt.deps.hold.get(await holdKey(who.name, attempt.id));
  if (held === null && deps.now() - heldAt < heldMissWindowMs) {
    // Stored moments ago: Workers KV may not show it at this Cloudflare location yet. Asked again, it will.
    return ended(error(409, "studio_in_progress", "This studio photo is still being made."), {
      outcome: "in_progress",
      ...about,
    });
  }
  if (held === null) {
    // Past its time in the hold.
    await who.ledger.settleStudio(attempt.id, attempt.claim, "held", "done");
    return gone(about);
  }
  attempt.deps.waitUntil(awaitPickupReceipt(request.signal, who, attempt.id, deps));
  const response = new Response(held, { headers: { "content-type": "application/json" } });
  return ended(response, { outcome: "held", ...about });
}

/** The receipt route deletes the drawing from the hold and ends the attempt; this only waits and logs. */
async function awaitPickupReceipt(
  signal: AbortSignal,
  who: Identified,
  attempt: string,
  deps: Dependencies,
): Promise<void> {
  const waited = deps.now();
  const log = (outcome: "received" | "stored" | "store_failed") =>
    console.log({ event: "studio_receipt", outcome, wait_ms: deps.now() - waited });
  try {
    const received = !signal.aborted && (await who.ledger.awaitReceipt(attempt, receiptWaitMs));
    log(received ? "received" : "stored");
  } catch {
    log("store_failed");
  }
}

/**
 * The phone has an attempt's drawing. Signed like every request; takes no use, asks no cap, and answers 200 for an
 * attempt it doesn't know, or one it was told about already.
 */
async function received(request: Request, deps: Dependencies): Promise<Response> {
  if (!deps.attempts) return error(404, "not_found_error", "No such endpoint.");
  const day = today(deps);
  const bytes = new Uint8Array(await request.arrayBuffer());
  if (bytes.length > 1_000) return error(413, "request_too_large", "The request is too large.");
  let body: unknown;
  try {
    body = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return error(400, "invalid_request_error", "The body isn't JSON.");
  }
  const fields = typeof body === "object" && body !== null && !Array.isArray(body) ? Object.keys(body) : [];
  const attempt = (body as { attempt?: unknown } | null)?.attempt;
  if (fields.length !== 1 || !isAttempt(attempt)) {
    return error(400, "invalid_request_error", "Not allowed: the body is one attempt.");
  }
  const who = identify(request, bytes, deps);
  if (!who.ledger) return who.response;
  const result = await who.ledger.receiveStudio(who.proof, attempt);
  if (!result.ok) return error(result.status, result.type, result.message);
  if (result.wasHeld) {
    // Best effort: what isn't deleted here expires by itself.
    await deps.attempts.hold.delete(await holdKey(who.name, attempt)).catch(() => {});
    // Once per attempt: a second receipt finds it done, not held. Not a request: it took no use.
    await count(deps, day, [{ kind: "pickup" }], who.ledger);
  }
  return Response.json({});
}

/** Google's drawing, once the device's use and today's image are taken, then the judge's verdict when asked for. */
async function draw(
  checked: { request: StudioRequest; check: boolean },
  taken: { giveBack: () => Promise<unknown>; remaining: number; day: string; ledger: DeviceLedger; countDay: string },
  about: StudioDetails,
  deps: Dependencies,
  started: number,
  note: StudioNote,
): Promise<StudioResult> {
  const googleStarted = deps.now();
  // Only that it threw: an exception's name or message could carry part of the request.
  const reply = await deps.callStudio(checked.request).catch(() => null);
  const drew = { ...about, google_ms: deps.now() - googleStarted };
  if (!reply?.ok) {
    const google: StudioOutcome = !reply
      ? { outcome: "google_failed", google: "threw" }
      : reply.failure === "http"
        ? { outcome: "google_failed", google: "http", google_status: reply.status }
        : { outcome: "google_failed", google: "no_image" };
    const failed = ended(error(502, "api_error", "Couldn't make the studio photo."), { ...google, ...drew });
    // Noted before the refund, which can throw: the record then still says how Google failed.
    note.record = failed.record;
    await taken.giveBack();
    await deps.returnDailyImage(taken.day);
    return failed;
  }
  const { image } = reply;
  // Counted once Google has drawn: the use and the image stay taken whatever the judge says. Started here and awaited
  // only before returning, so a slow count never eats into the judge's share of the studio deadline.
  const counting = count(deps, taken.countDay, [{ kind: "request", feature: "studio" }, { kind: "image" }], taken.ledger);
  const headers: Record<string, string> = {
    "x-fitme-remaining": String(taken.remaining),
    "x-fitme-draw-ms": String(deps.now() - started),
  };
  if (!checked.check) {
    const drawing = JSON.stringify({ image: image.data, mime_type: image.mimeType });
    await counting;
    return { ...ended(jsonResponse(drawing, headers), { outcome: "drawn", ...drew }), drawing };
  }
  const judged = await judge(checked.request.image, image, checked.request.category, deps, started, taken.countDay);
  const drawing = JSON.stringify({ image: image.data, mime_type: image.mimeType, ...judged.body });
  await counting;
  return { ...ended(jsonResponse(drawing, { ...headers, ...judged.headers }), { ...judged.record, ...drew }), drawing };
}

/** As `Response.json`, from the JSON text: the same text is what a drawing's hold keeps. */
function jsonResponse(json: string, headers: Record<string, string>): Response {
  return new Response(json, { headers: { ...headers, "content-type": "application/json" } });
}

/** The validated request's fixed values for the log: each left out when the request had none. */
function describeStudio(request: StudioRequest): StudioDetails {
  const { category, background, neckline, name } = request;
  return {
    ...(category === undefined ? {} : { category }),
    background,
    ...(neckline === undefined ? {} : { neckline }),
    has_name: name !== undefined,
  };
}

/**
 * Staging only: a drawing judged again without drawing anything, so a change to the judge can be measured on earlier
 * drawings (the ingestion runner's --rejudge). Counted as a studio use; never takes one of today's images, and never
 * asks Google for one.
 */
async function judgeOnly(
  request: Request,
  bytes: Uint8Array,
  body: unknown,
  deps: Dependencies,
  day: string,
): Promise<StudioResult> {
  const event = "studio_judge_only";
  if (!deps.config.unattestedAllowance) {
    return ended(error(404, "not_found_error", "No such endpoint."), { outcome: "not_found" }, event);
  }
  const checked = validateJudgeOnly(body, deps.config.maxStudioBytes);
  if (!checked.ok) {
    return ended(error(400, "invalid_request_error", `Not allowed: ${checked.reason}.`), { outcome: "invalid" }, event);
  }
  const { image, drawing, category } = checked.request;
  const about: StudioDetails = category === undefined ? {} : { category };
  const verdict = await authorize(request, bytes, "studio", deps);
  if (!verdict.ledger) {
    const refused = { outcome: "refused" as const, status: verdict.status, type: verdict.type };
    return ended(verdict.response, { ...refused, ...about }, event);
  }
  // Not awaited before the judge, as in `draw`: the count never holds up the verdict, only the reply.
  const counting = count(deps, day, [{ kind: "request", feature: "studio" }], verdict.ledger);
  const judged = await judge(image, drawing, category, deps, deps.now(), day);
  await counting;
  const response = Response.json(judged.body, {
    headers: { "x-fitme-remaining": String(verdict.remaining), ...judged.headers },
  });
  return ended(response, { ...judged.record, ...about }, event);
}

/**
 * Claude's verdict on a drawing, inside what's left of the studio deadline, as the response's fields and headers and
 * the log record's. Anything short of a well-formed verdict is "unavailable": the app keeps its phone version.
 */
async function judge(
  upload: string,
  drawing: { data: string; mimeType: string },
  category: Category | undefined,
  deps: Dependencies,
  started: number,
  day: string,
): Promise<{
  body: { verdict: Verdict | null; judge?: "unavailable" };
  headers: Record<string, string>;
  record: StudioOutcome & StudioDetails;
}> {
  const judgeStarted = deps.now();
  const model = deps.config.allowedModels[0];
  const answer = await askJudge(model ? judgeRequest(upload, drawing, category, model) : null, deps, started);
  if (answer.tokens + answer.estimated > 0) await deps.addTokens(answer.tokens + answer.estimated);
  // Measured tokens only: the estimate is for the cap, never usage.
  await count(deps, day, tokens("judge", answer.usage));
  const elapsed = deps.now() - judgeStarted;
  const headers = { "x-fitme-judge-ms": String(elapsed), "x-fitme-judge-tokens": String(answer.tokens) };
  const measured: StudioDetails = {
    judge_ms: elapsed,
    judge_tokens: answer.tokens,
    ...(answer.estimated > 0 ? { judge_tokens_estimated: answer.estimated } : {}),
  };
  if ("why" in answer) {
    const record = { outcome: "judge_unavailable" as const, judge_why: answer.why, ...measured };
    return { body: { verdict: null, judge: "unavailable" }, headers, record };
  }
  const { verdict } = answer;
  const { same, problems } = verdict;
  const outcome: StudioOutcome = same ? { outcome: "same" } : { outcome: "different", problems };
  return { body: { verdict }, headers, record: { ...outcome, ...measured } };
}

/** Tokens the judge used, and the estimate counted when its call failed (see `judgeTokensIfFailed`). */
type JudgeAnswer = { tokens: number; estimated: number; usage: ModelUsage[] } & (
  | { verdict: Verdict }
  | { why: JudgeUnavailable }
);

async function askJudge(
  body: Record<string, unknown> | null,
  deps: Dependencies,
  started: number,
): Promise<JudgeAnswer> {
  if (!body) return { why: "no_request", tokens: 0, estimated: 0, usage: [] };
  if (!(await deps.underDailyCap())) return { why: "daily_cap", tokens: 0, estimated: 0, usage: [] };
  // What's left of the deadline is measured right before the call, after the cap's lookup has taken its time.
  const timeLeft = Math.min(judgeTimeoutMs, studioDeadlineMs - (deps.now() - started));
  if (timeLeft < shortestJudgeMs) return { why: "no_time_left", tokens: 0, estimated: 0, usage: [] };
  try {
    const reply = await deps.callJudge(body, timeLeft);
    const usage = usageOf(reply.message);
    const verdict = readVerdict(reply.message);
    if (!verdict) return { why: "no_verdict", tokens: reply.tokens, estimated: 0, usage };
    return { verdict, tokens: reply.tokens, estimated: 0, usage };
  } catch {
    return { why: "failed_or_timed_out", tokens: 0, estimated: judgeTokensIfFailed, usage: [] };
  }
}

/** A refusal carries its status and type apart from the response, for the studio log. */
type Authorization =
  | { ledger: DeviceLedger; remaining: number; response?: never }
  | { ledger?: never; remaining?: never; response: Response; status: number; type: string };

/** Attested devices sign the body; on Staging, a device without App Attest may use an install ID instead. */
async function authorize(
  request: Request,
  body: Uint8Array,
  feature: Feature,
  deps: Dependencies,
): Promise<Authorization> {
  const who = identify(request, body, deps);
  if (!who.ledger) return who;
  const verdict =
    who.proof.kind === "assertion"
      ? await who.ledger.authorize(who.proof.assertion, body, feature, deps.config.appIds)
      : await who.ledger.authorizeUnattested(feature);
  if (!verdict.ok) return refused(verdict.status, verdict.type, verdict.message);
  return { ledger: who.ledger, remaining: verdict.remaining };
}

/** The device a request names, and how it proves it; checked by the device's ledger. */
type Identity =
  | { ledger: DeviceLedger; name: string; proof: Proof; response?: never }
  | { ledger?: never; response: Response; status: number; type: string };

function identify(request: Request, body: Uint8Array, deps: Dependencies): Identity {
  const keyId = request.headers.get("x-fitme-key-id");
  const assertion = request.headers.get("x-fitme-assertion");
  const installId = request.headers.get("x-fitme-install-id");
  if (keyId && assertion) {
    const name = `key:${keyId}`;
    const proof: Proof = { kind: "assertion", assertion, clientData: body, appIds: deps.config.appIds };
    return { ledger: deps.device(name), name, proof };
  }
  if (installId && deps.config.unattestedAllowance && /^[0-9A-Fa-f-]{36}$/.test(installId)) {
    const name = `install:${installId}`;
    return { ledger: deps.device(name), name, proof: { kind: "install" } };
  }
  return { response: error(401, "attestation_required", "This app install isn't verified."), status: 401, type: "attestation_required" };
}

function refused(status: number, type: string, message: string): Extract<Authorization, { response: Response }> {
  return { response: error(status, type, message), status, type };
}

/** The UTC day a request's counts go under. */
function today(deps: Dependencies): string {
  return dayOf(new Date(deps.now()));
}

function tokens(line: Feature | "judge", usage: ModelUsage[]): TotalsEvent[] {
  return usage.map((counted) => ({ kind: "tokens", line, usage: counted }));
}

/**
 * Adds `events` to the day's totals. With a request or a pickup, the device notes the day first, and the phone is
 * counted with them the first time that day (see `DeviceRules.markSeen`). Best effort: a failure here never changes
 * the reply, and is logged only as a failure (the events could name nothing, but an exception's text might).
 */
async function count(deps: Dependencies, day: string, events: TotalsEvent[], ledger?: DeviceLedger): Promise<void> {
  if (!deps.totals || events.length === 0) return;
  try {
    const counted = events.some((event) => event.kind === "request" || event.kind === "pickup");
    const seen = counted && ledger ? await ledger.markSeen(day).catch(() => null) : null;
    const phone: TotalsEvent[] = seen ? [{ kind: "phone", isNew: seen === "new" }] : [];
    await deps.totals.count(day, [...events, ...phone]);
  } catch {
    console.log({ event: "totals", outcome: "failed" });
  }
}

export function error(status: number, type: string, message: string): Response {
  return Response.json({ type: "error", error: { type, message } }, { status });
}
