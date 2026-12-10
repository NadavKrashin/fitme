// Routes and rules, with storage and Anthropic injected (see worker.ts for the real ones, the tests for fakes).
//
//   GET  /v1/attest/challenge  -> { challenge }               a fresh, signed challenge
//   POST /v1/attest            { keyId, attestation, challenge } -> 204   registers a device's key
//   POST /v1/messages          Messages API body; headers name the feature and prove the device -> Claude's reply
//   POST /v1/studio            { image, background, category?, name?, neckline?, check? }; headers prove the device
//                              -> { image, mime_type }: the piece redrawn as a studio photo by Google's model; with
//                              check, also { verdict: { same, problems } }, or { verdict: null, judge: "unavailable" }
//   POST /v1/studio            { judgeOnly: true, image, drawing, category? } (Staging only) -> { verdict, judge? }:
//                              an earlier drawing judged again, nothing drawn
//
// Errors use the Messages API's error shape, { type: "error", error: { type, message } }, so the app decodes them
// the same way as Anthropic's.
import type { AttestEnvironment, AttestedKey } from "./attest";
import { base64ToBytes } from "./attest";
import { checkChallenge, makeChallenge } from "./challenge";
import type { Allowance } from "./ledger";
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

/** One device's ledger. Each call is atomic for that device. */
export interface DeviceLedger {
  register(key: AttestedKey): Promise<boolean>;
  authorize(assertion: string, clientData: Uint8Array, feature: Feature, appIds: string[]): Promise<DeviceVerdict>;
  authorizeUnattested(feature: Feature): Promise<DeviceVerdict>;
  returnUse(feature: Feature): Promise<void>;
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
}

/**
 * The app waits 90 s for a studio photo. Google gets 60 of them; the judge gets what's left of 85, at most 25, and
 * isn't started with less than 3.
 */
const studioDeadlineMs = 85_000;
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
  if (reply.status >= 500 || reply.status === 429) await verdict.ledger.returnUse(feature);
  if (reply.tokens > 0) await deps.addTokens(reply.tokens);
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

type StudioResult = { response: Response; record: Omit<StudioRecord, "total_ms"> };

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
  if (config.paused) {
    return ended(error(503, "ai_paused", "FitMe's AI features are paused for now."), { outcome: "paused" });
  }

  const bytes = new Uint8Array(await request.arrayBuffer());
  const tooLarge = () => ended(error(413, "request_too_large", "The photo is too large."), { outcome: "too_large" });
  // A judge-only body carries two images (the photo and its drawing); every other, one.
  if (bytes.length > judgeOnlyBytesFactor * config.maxStudioBytes) return tooLarge();
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return ended(error(400, "invalid_request_error", "The body isn't JSON."), { outcome: "invalid" });
  }
  if (isJudgeOnly(parsed)) return judgeOnly(request, bytes, parsed, deps);
  if (bytes.length > config.maxStudioBytes) return tooLarge();
  const checked = validateStudio(parsed, config.maxStudioBytes);
  if (!checked.ok) {
    return ended(error(400, "invalid_request_error", `Not allowed: ${checked.reason}.`), { outcome: "invalid" });
  }
  const about = describeStudio(checked.request);
  // A checked drawing is only kept with the judge's verdict: past today's token cap there would be none, so nothing
  // is drawn, and neither the device's use nor today's image is taken.
  if (checked.check && !(await deps.underDailyCap())) {
    const response = error(503, "daily_cap", "FitMe's AI is at capacity for today. Try again tomorrow.");
    return ended(response, { outcome: "token_cap", ...about });
  }

  const verdict = await authorize(request, bytes, "studio", deps);
  if (!verdict.ledger) {
    return ended(verdict.response, { outcome: "refused", status: verdict.status, type: verdict.type, ...about });
  }
  const day = await deps.takeDailyImage();
  if (!day) {
    await verdict.ledger.returnUse("studio");
    const response = error(503, "daily_cap", "Studio photos are at capacity for today. Try again tomorrow.");
    return ended(response, { outcome: "image_cap", ...about });
  }
  return draw(checked, { ...verdict, day }, about, deps, started, note);
}

/** Google's drawing, once the device's use and today's image are taken, then the judge's verdict when asked for. */
async function draw(
  checked: { request: StudioRequest; check: boolean },
  taken: { ledger: DeviceLedger; remaining: number; day: string },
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
    await taken.ledger.returnUse("studio");
    await deps.returnDailyImage(taken.day);
    return failed;
  }
  const { image } = reply;
  const headers: Record<string, string> = {
    "x-fitme-remaining": String(taken.remaining),
    "x-fitme-draw-ms": String(deps.now() - started),
  };
  if (!checked.check) {
    const response = Response.json({ image: image.data, mime_type: image.mimeType }, { headers });
    return ended(response, { outcome: "drawn", ...drew });
  }
  const judged = await judge(checked.request.image, image, checked.request.category, deps, started);
  const response = Response.json(
    { image: image.data, mime_type: image.mimeType, ...judged.body },
    { headers: { ...headers, ...judged.headers } },
  );
  return ended(response, { ...judged.record, ...drew });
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
  const judged = await judge(image, drawing, category, deps, deps.now());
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
): Promise<{
  body: { verdict: Verdict | null; judge?: "unavailable" };
  headers: Record<string, string>;
  record: StudioOutcome & StudioDetails;
}> {
  const judgeStarted = deps.now();
  const model = deps.config.allowedModels[0];
  const answer = await askJudge(model ? judgeRequest(upload, drawing, category, model) : null, deps, started);
  if (answer.tokens + answer.estimated > 0) await deps.addTokens(answer.tokens + answer.estimated);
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
type JudgeAnswer = { tokens: number; estimated: number } & ({ verdict: Verdict } | { why: JudgeUnavailable });

async function askJudge(
  body: Record<string, unknown> | null,
  deps: Dependencies,
  started: number,
): Promise<JudgeAnswer> {
  if (!body) return { why: "no_request", tokens: 0, estimated: 0 };
  if (!(await deps.underDailyCap())) return { why: "daily_cap", tokens: 0, estimated: 0 };
  // What's left of the deadline is measured right before the call, after the cap's lookup has taken its time.
  const timeLeft = Math.min(judgeTimeoutMs, studioDeadlineMs - (deps.now() - started));
  if (timeLeft < shortestJudgeMs) return { why: "no_time_left", tokens: 0, estimated: 0 };
  try {
    const reply = await deps.callJudge(body, timeLeft);
    const verdict = readVerdict(reply.message);
    if (!verdict) return { why: "no_verdict", tokens: reply.tokens, estimated: 0 };
    return { verdict, tokens: reply.tokens, estimated: 0 };
  } catch {
    return { why: "failed_or_timed_out", tokens: 0, estimated: judgeTokensIfFailed };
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
  const keyId = request.headers.get("x-fitme-key-id");
  const assertion = request.headers.get("x-fitme-assertion");
  const installId = request.headers.get("x-fitme-install-id");
  let ledger: DeviceLedger;
  let verdict: DeviceVerdict;
  if (keyId && assertion) {
    ledger = deps.device(`key:${keyId}`);
    verdict = await ledger.authorize(assertion, body, feature, deps.config.appIds);
  } else if (installId && deps.config.unattestedAllowance && /^[0-9A-Fa-f-]{36}$/.test(installId)) {
    ledger = deps.device(`install:${installId}`);
    verdict = await ledger.authorizeUnattested(feature);
  } else {
    return refused(401, "attestation_required", "This app install isn't verified.");
  }
  if (!verdict.ok) return refused(verdict.status, verdict.type, verdict.message);
  return { ledger, remaining: verdict.remaining };
}

function refused(status: number, type: string, message: string): Authorization {
  return { response: error(status, type, message), status, type };
}

export function error(status: number, type: string, message: string): Response {
  return Response.json({ type: "error", error: { type, message } }, { status });
}
