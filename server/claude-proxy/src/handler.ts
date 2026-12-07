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
import { judgeRequest, readVerdict, type Verdict } from "./judge";
import { isJudgeOnly, validateJudgeOnly, validateStudio, type Category, type StudioRequest } from "./studio";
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
   * Asks Google's image model for the studio photo. Resolves to the image, or to null when Google answered without
   * one (an error status, or a reply with no image). Rejects when Google can't be reached or doesn't answer in time.
   */
  callStudio(request: StudioRequest): Promise<{ data: string; mimeType: string } | null>;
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

/**
 * One studio photo. The device's monthly use and one of today's images are taken before Google is asked, and both
 * are given back when no image comes of it. With `check`, Claude then judges the drawing (see judge.ts); the use and
 * the image stay taken whatever the judge says, since Google has drawn. The photo is never logged.
 */
async function studio(request: Request, deps: Dependencies): Promise<Response> {
  const { config } = deps;
  const started = deps.now();
  if (config.paused) return error(503, "ai_paused", "FitMe's AI features are paused for now.");

  const bytes = new Uint8Array(await request.arrayBuffer());
  // A judge-only body carries two images (the photo and its drawing); every other, one.
  if (bytes.length > judgeOnlyBytesFactor * config.maxStudioBytes) {
    return error(413, "request_too_large", "The photo is too large.");
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return error(400, "invalid_request_error", "The body isn't JSON.");
  }
  if (isJudgeOnly(parsed)) return judgeOnly(request, bytes, parsed, deps);
  if (bytes.length > config.maxStudioBytes) return error(413, "request_too_large", "The photo is too large.");
  const checked = validateStudio(parsed, config.maxStudioBytes);
  if (!checked.ok) return error(400, "invalid_request_error", `Not allowed: ${checked.reason}.`);
  // A checked drawing is only kept with the judge's verdict: past today's token cap there would be none, so nothing
  // is drawn, and neither the device's use nor today's image is taken.
  if (checked.check && !(await deps.underDailyCap())) {
    return error(503, "daily_cap", "FitMe's AI is at capacity for today. Try again tomorrow.");
  }

  const verdict = await authorize(request, bytes, "studio", deps);
  if (!verdict.ledger) return verdict.response;
  const day = await deps.takeDailyImage();
  if (!day) {
    await verdict.ledger.returnUse("studio");
    return error(503, "daily_cap", "Studio photos are at capacity for today. Try again tomorrow.");
  }

  const image = await deps.callStudio(checked.request).catch((failure: unknown) => {
    // The name only: a message could carry part of the request.
    const name = failure instanceof Error ? failure.name : typeof failure;
    console.warn(`Studio photo failed: the call to Google threw ${name}`);
    return null;
  });
  if (!image) {
    await verdict.ledger.returnUse("studio");
    await deps.returnDailyImage(day);
    return error(502, "api_error", "Couldn't make the studio photo.");
  }
  const headers: Record<string, string> = {
    "x-fitme-remaining": String(verdict.remaining),
    "x-fitme-draw-ms": String(deps.now() - started),
  };
  if (!checked.check) return Response.json({ image: image.data, mime_type: image.mimeType }, { headers });
  const judged = await judge(checked.request.image, image, checked.request.category, deps, started);
  return Response.json(
    { image: image.data, mime_type: image.mimeType, ...judged.body },
    { headers: { ...headers, ...judged.headers } },
  );
}

/**
 * Staging only: a drawing judged again without drawing anything, so a change to the judge can be measured on earlier
 * drawings (the ingestion runner's --rejudge). Counted as a studio use; never takes one of today's images, and never
 * asks Google for one.
 */
async function judgeOnly(request: Request, bytes: Uint8Array, body: unknown, deps: Dependencies): Promise<Response> {
  if (!deps.config.unattestedAllowance) return error(404, "not_found_error", "No such endpoint.");
  const checked = validateJudgeOnly(body, deps.config.maxStudioBytes);
  if (!checked.ok) return error(400, "invalid_request_error", `Not allowed: ${checked.reason}.`);
  const verdict = await authorize(request, bytes, "studio", deps);
  if (!verdict.ledger) return verdict.response;
  const { image, drawing, category } = checked.request;
  const judged = await judge(image, drawing, category, deps, deps.now());
  return Response.json(judged.body, {
    headers: { "x-fitme-remaining": String(verdict.remaining), ...judged.headers },
  });
}

/**
 * Claude's verdict on a drawing, inside what's left of the studio deadline, as the response's fields and headers.
 * Anything short of a well-formed verdict is "unavailable": the app keeps its phone version.
 */
async function judge(
  upload: string,
  drawing: { data: string; mimeType: string },
  category: Category | undefined,
  deps: Dependencies,
  started: number,
): Promise<{ body: { verdict: Verdict | null; judge?: "unavailable" }; headers: Record<string, string> }> {
  const judgeStarted = deps.now();
  const model = deps.config.allowedModels[0];
  const body = model ? judgeRequest(upload, drawing, category, model) : null;
  let found: Verdict | null = null;
  let tokens = 0;
  let estimated = 0;
  let why = "judged";
  // What's left of the deadline is measured right before the call, after the cap's lookup has taken its time.
  const timeLeft = () => Math.min(judgeTimeoutMs, studioDeadlineMs - (deps.now() - started));
  if (!body) {
    why = "no request";
  } else if (!(await deps.underDailyCap())) {
    why = "daily cap";
  } else if (timeLeft() < shortestJudgeMs) {
    why = "no time left";
  } else {
    try {
      const reply = await deps.callJudge(body, timeLeft());
      tokens = reply.tokens;
      found = readVerdict(reply.message);
      if (!found) why = "no verdict in the reply";
    } catch {
      why = "failed or timed out";
      estimated = judgeTokensIfFailed;
    }
  }
  if (tokens + estimated > 0) await deps.addTokens(tokens + estimated);
  const elapsed = deps.now() - judgeStarted;
  const counted = estimated > 0 ? `, ${estimated} estimated counted toward the cap` : "";
  console.log(`Studio judge: ${found ? "judged" : `unavailable (${why})`} in ${elapsed} ms, ${tokens} tokens${counted}`);
  return {
    body: found ? { verdict: found } : { verdict: null, judge: "unavailable" },
    headers: { "x-fitme-judge-ms": String(elapsed), "x-fitme-judge-tokens": String(tokens) },
  };
}

type Authorization =
  | { ledger: DeviceLedger; remaining: number; response?: never }
  | { ledger?: never; remaining?: never; response: Response };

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
    return { response: error(401, "attestation_required", "This app install isn't verified.") };
  }
  if (!verdict.ok) return { response: error(verdict.status, verdict.type, verdict.message) };
  return { ledger, remaining: verdict.remaining };
}

export function error(status: number, type: string, message: string): Response {
  return Response.json({ type: "error", error: { type, message } }, { status });
}
