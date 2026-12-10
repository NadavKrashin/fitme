import { afterEach, describe, expect, it, vi } from "vitest";
import { DeviceRules } from "../src/device";
import { handle, judgeTokensIfFailed, type Config, type Dependencies } from "../src/handler";
import { takeDailyImage, type DailyImages, type DeviceRecord } from "../src/ledger";

// The one record each studio request logs: what Workers Logs keeps to tell a judge's "different" from a failure.

const installId = "6F9619FF-8B86-D011-B42D-00CF4FC964FF";
const photo = "/9j/4AAQSkZJRgABAQAAAQABAAD" + "A".repeat(400);
const drawing = "/9j/drawnStudioPhoto" + "B".repeat(100);
const drawn = { ok: true as const, image: { data: drawing, mimeType: "image/jpeg" } };

function config(overrides: Partial<Config> = {}): Config {
  return {
    appIds: ["4ARX779852.io.github.nadavkrashin.fitme"],
    attestEnvironments: ["production"],
    allowedModels: ["claude-opus-5-5"],
    allowance: {},
    unattestedAllowance: { studio: 5 },
    dailyTokenCap: 1_000_000,
    paused: false,
    challengeSecret: "test secret",
    maxBodyBytes: 4_500_000,
    dailyImageCap: 10,
    maxStudioBytes: 2_000_000,
    ...overrides,
  };
}

function reply(verdict: unknown, stopReason = "end_turn") {
  return { message: { stop_reason: stopReason, content: [{ type: "text", text: JSON.stringify(verdict) }] }, tokens: 1500 };
}

/** Real device rules and daily images; Google and the judge faked, each taking a set time on the clock. */
function server(
  settings: Config,
  {
    google = async () => drawn,
    judge = async () => reply({ same: true, problems: [] }),
    underCap = true,
    googleMs = 0,
    judgeMs = 0,
    replaced = {},
  }: {
    google?: Dependencies["callStudio"];
    judge?: Dependencies["callJudge"];
    underCap?: boolean;
    googleMs?: number;
    judgeMs?: number;
    /** Dependencies swapped in whole, to make one of them fail. */
    replaced?: Partial<Dependencies>;
  } = {},
) {
  const records = new Map<string, DeviceRecord>();
  let images: DailyImages | undefined;
  const clock = { ms: Date.parse("2026-12-10T12:00:00Z") };
  const deps: Dependencies = {
    config: settings,
    device: (name) =>
      new DeviceRules(
        { get: async () => records.get(name), put: async (record) => void records.set(name, record) },
        settings.allowance,
        settings.unattestedAllowance,
        () => new Date(clock.ms),
      ),
    underDailyCap: async () => underCap,
    addTokens: async () => {},
    verifyAttestation: async () => {
      throw new Error("not used");
    },
    callClaude: vi.fn(async () => ({ status: 200, body: {}, tokens: 0 })),
    takeDailyImage: async () => {
      const taken = takeDailyImage(images, settings.dailyImageCap, new Date(clock.ms));
      if (taken) images = taken;
      return taken?.day ?? null;
    },
    returnDailyImage: async () => {
      images = undefined;
    },
    callStudio: async (request) => {
      clock.ms += googleMs;
      return google(request);
    },
    callJudge: async (body, timeoutMs) => {
      clock.ms += judgeMs;
      return judge(body, timeoutMs);
    },
    now: () => clock.ms,
    ...replaced,
  };
  return { fetch: (request: Request) => handle(request, deps) };
}

function post(body: unknown, headers: Record<string, string> = { "x-fitme-install-id": installId }) {
  return new Request("https://proxy.test/v1/studio", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

const checked = { image: photo, background: "white", category: "top", name: "Navy striped sweatshirt", neckline: "boat", check: true };
const about = { category: "top", background: "white", neckline: "boat", has_name: true };
const again = { judgeOnly: true, image: photo, drawing, category: "shoes" };

/** Every console call during `run`, each as its list of arguments. */
async function consoleCalls(run: () => Promise<unknown>): Promise<unknown[][]> {
  const calls: unknown[][] = [];
  for (const level of ["log", "info", "warn", "error", "debug"] as const) {
    vi.spyOn(console, level).mockImplementation((...args: unknown[]) => void calls.push(args));
  }
  await run();
  return calls;
}

/** The single record `request` logs, checked to be the only console call it made, with one argument. */
async function recordOf(proxy: ReturnType<typeof server>, request: Request): Promise<unknown> {
  const calls = await consoleCalls(() => proxy.fetch(request));
  expect(calls).toHaveLength(1);
  expect(calls[0]).toHaveLength(1);
  return calls[0][0];
}

afterEach(() => vi.restoreAllMocks());

describe("the studio request's log record", () => {
  it("drawn: a drawing without a check, with the time Google took and the whole request's", async () => {
    const { check, ...withoutCheck } = checked;
    void check;
    const proxy = server(config(), { googleMs: 41_000 });
    expect(await recordOf(proxy, post(withoutCheck))).toStrictEqual({
      event: "studio",
      outcome: "drawn",
      ...about,
      google_ms: 41_000,
      total_ms: 41_000,
    });
  });

  it("same: the judge's verdict, its time and its tokens", async () => {
    const proxy = server(config(), { googleMs: 30_000, judgeMs: 4_600 });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "same",
      ...about,
      google_ms: 30_000,
      judge_ms: 4_600,
      judge_tokens: 1500,
      total_ms: 34_600,
    });
  });

  it("different: with the judge's problem codes", async () => {
    const proxy = server(config(), { judge: async () => reply({ same: false, problems: ["neckline", "color"] }) });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "different",
      problems: ["neckline", "color"],
      ...about,
      google_ms: 0,
      judge_ms: 0,
      judge_tokens: 1500,
      total_ms: 0,
    });
  });

  it("judge_unavailable: a failed call, with the estimate counted apart from measured tokens", async () => {
    const judge = async () => {
      throw new DOMException("The operation timed out.", "TimeoutError");
    };
    const proxy = server(config(), { judge, judgeMs: 25_000 });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "judge_unavailable",
      judge_why: "failed_or_timed_out",
      ...about,
      google_ms: 0,
      judge_ms: 25_000,
      judge_tokens: 0,
      judge_tokens_estimated: judgeTokensIfFailed,
      total_ms: 25_000,
    });
  });

  it("judge_unavailable: a reply without a verdict, measured, nothing estimated", async () => {
    const proxy = server(config(), { judge: async () => reply({ same: "maybe" }) });
    expect(await recordOf(proxy, post(checked))).toMatchObject({ outcome: "judge_unavailable", judge_why: "no_verdict", judge_tokens: 1500 });
    expect(await recordOf(proxy, post(checked))).not.toHaveProperty("judge_tokens_estimated");
  });

  it("judge_unavailable: too little time left to start the judge", async () => {
    const proxy = server(config(), { googleMs: 83_000 });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "judge_unavailable",
      judge_why: "no_time_left",
      ...about,
      google_ms: 83_000,
      judge_ms: 0,
      judge_tokens: 0,
      total_ms: 83_000,
    });
  });

  it("judge_unavailable: no model to judge with", async () => {
    const proxy = server(config({ allowedModels: [] }));
    expect(await recordOf(proxy, post(checked))).toMatchObject({ outcome: "judge_unavailable", judge_why: "no_request" });
  });

  it("google_failed: an error status, with the status", async () => {
    const proxy = server(config(), { google: async () => ({ ok: false, failure: "http", status: 429 }), googleMs: 1_200 });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "google_failed",
      google: "http",
      google_status: 429,
      ...about,
      google_ms: 1_200,
      total_ms: 1_200,
    });
  });

  it("google_failed: a reply with no image", async () => {
    const proxy = server(config(), { google: async () => ({ ok: false, failure: "no_image" }) });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "google_failed",
      google: "no_image",
      ...about,
      google_ms: 0,
      total_ms: 0,
    });
  });

  it("google_failed: a call that threw, without the exception's name or message", async () => {
    const google = async () => {
      throw new DOMException(`The operation timed out for ${photo.slice(0, 40)}`, "TimeoutError");
    };
    const proxy = server(config(), { google, googleMs: 60_000 });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "google_failed",
      google: "threw",
      ...about,
      google_ms: 60_000,
      total_ms: 60_000,
    });
  });

  it("image_cap: the day's studio photos are spent", async () => {
    const proxy = server(config({ dailyImageCap: 0 }));
    expect(await recordOf(proxy, post(checked))).toStrictEqual({ event: "studio", outcome: "image_cap", ...about, total_ms: 0 });
  });

  it("refused: the device's own refusal, by status and type", async () => {
    const proxy = server(config({ unattestedAllowance: { tag: 5 } }));
    expect(await recordOf(proxy, post(checked))).toStrictEqual({
      event: "studio",
      outcome: "refused",
      status: 429,
      type: "allowance_exceeded",
      ...about,
      total_ms: 0,
    });
  });

  it("refused: an install that isn't verified", async () => {
    const proxy = server(config());
    expect(await recordOf(proxy, post(checked, {}))).toStrictEqual({
      event: "studio",
      outcome: "refused",
      status: 401,
      type: "attestation_required",
      ...about,
      total_ms: 0,
    });
  });

  it("token_cap: a checked drawing past the day's token cap", async () => {
    const proxy = server(config(), { underCap: false });
    expect(await recordOf(proxy, post(checked))).toStrictEqual({ event: "studio", outcome: "token_cap", ...about, total_ms: 0 });
  });

  it("invalid: a body that isn't JSON, and one that fails validation, without the reason", async () => {
    const proxy = server(config());
    expect(await recordOf(proxy, post("{nope"))).toStrictEqual({ event: "studio", outcome: "invalid", total_ms: 0 });
    expect(await recordOf(proxy, post({ ...checked, background: "a beach" }))).toStrictEqual({
      event: "studio",
      outcome: "invalid",
      total_ms: 0,
    });
  });

  it("too_large: a body over the limit", async () => {
    const proxy = server(config({ maxStudioBytes: 200 }));
    expect(await recordOf(proxy, post(checked))).toStrictEqual({ event: "studio", outcome: "too_large", total_ms: 0 });
  });

  it("paused", async () => {
    const proxy = server(config({ paused: true }));
    expect(await recordOf(proxy, post(checked))).toStrictEqual({ event: "studio", outcome: "paused", total_ms: 0 });
  });

  it("leaves out what the request didn't send, and says when it had no name", async () => {
    const proxy = server(config());
    expect(await recordOf(proxy, post({ image: photo, background: "lightGray" }))).toStrictEqual({
      event: "studio",
      outcome: "drawn",
      background: "lightGray",
      has_name: false,
      google_ms: 0,
      total_ms: 0,
    });
  });
});

describe("the judge-only request's log record", () => {
  it("same, different or unavailable, with the category and the judge's numbers", async () => {
    const proxy = server(config(), { judge: async () => reply({ same: false, problems: ["count"] }), judgeMs: 3_000 });
    expect(await recordOf(proxy, post(again))).toStrictEqual({
      event: "studio_judge_only",
      outcome: "different",
      problems: ["count"],
      category: "shoes",
      judge_ms: 3_000,
      judge_tokens: 1500,
      total_ms: 3_000,
    });
    expect(await recordOf(server(config()), post(again))).toMatchObject({ event: "studio_judge_only", outcome: "same" });
  });

  it("not_found on Production", async () => {
    const proxy = server(config({ unattestedAllowance: null }));
    expect(await recordOf(proxy, post(again))).toStrictEqual({ event: "studio_judge_only", outcome: "not_found", total_ms: 0 });
  });

  it("invalid, without the reason", async () => {
    const proxy = server(config());
    expect(await recordOf(proxy, post({ ...again, name: "Black boots" }))).toStrictEqual({
      event: "studio_judge_only",
      outcome: "invalid",
      total_ms: 0,
    });
  });

  it("refused", async () => {
    const proxy = server(config());
    expect(await recordOf(proxy, post(again, {}))).toStrictEqual({
      event: "studio_judge_only",
      outcome: "refused",
      status: 401,
      type: "attestation_required",
      category: "shoes",
      total_ms: 0,
    });
  });
});

describe("the record when the handler throws", () => {
  const failure = new Error("storage unavailable for /9j/secret");

  it("error: a dependency rejects before Google is asked, and the handler still rejects with it", async () => {
    const proxy = server(config(), { replaced: { takeDailyImage: async () => Promise.reject(failure) } });
    const calls = await consoleCalls(() => expect(proxy.fetch(post(checked))).rejects.toBe(failure));
    expect(calls).toStrictEqual([[{ event: "studio", outcome: "error", total_ms: 0 }]]);
  });

  it("keeps Google's failure when giving today's image back then rejects", async () => {
    const proxy = server(config(), {
      google: async () => ({ ok: false, failure: "http", status: 429 }),
      googleMs: 900,
      replaced: { returnDailyImage: async () => Promise.reject(failure) },
    });
    const calls = await consoleCalls(() => expect(proxy.fetch(post(checked))).rejects.toBe(failure));
    expect(calls).toStrictEqual([
      [
        {
          event: "studio",
          outcome: "google_failed",
          google: "http",
          google_status: 429,
          ...about,
          google_ms: 900,
          total_ms: 900,
        },
      ],
    ]);
  });
});

describe("what the log never holds", () => {
  const marks = {
    image: "IMAGEMARKQ7",
    name: "Namemark Zq jacket",
    installId: "ABCDEF12-3456-7890-ABCD-EF1234567890",
    keyId: "KEYIDMARKX9",
    drawing: "DRAWINGMARKW4",
    field: "FIELDMARKV3",
  };
  const markedPhoto = "/9j/" + marks.image + "A".repeat(200);
  const markedDrawing = "/9j/" + marks.drawing + "B".repeat(100);
  const markedBody = { image: markedPhoto, background: "white", category: "top", name: marks.name, check: true };
  // An install ID with the key ID beside it: the key ID alone (no assertion) isn't used, so the install ID decides.
  const headers = { "x-fitme-install-id": marks.installId, "x-fitme-key-id": marks.keyId };

  async function logged(proxy: ReturnType<typeof server>, body: unknown): Promise<string> {
    const calls = await consoleCalls(() => proxy.fetch(post(body, headers)));
    expect(calls.length).toBeGreaterThan(0);
    return calls.map((args) => args.map((arg) => JSON.stringify(arg)).join(" ")).join("\n");
  }

  const google: Dependencies["callStudio"] = async () => ({ ok: true, image: { data: markedDrawing, mimeType: "image/jpeg" } });
  it.each([
    ["a drawing the judge finds the same", "same", server(config(), { google })],
    ["a drawing the judge finds different", "different", server(config(), { google, judge: async () => reply({ same: false, problems: ["color"] }) })],
  ])("holds none of the request's photo, drawing, name, IDs or address in %s", async (_, outcome, proxy) => {
    const text = await logged(proxy, markedBody);
    expect(text).toContain(`"outcome":"${outcome}"`);
    for (const mark of Object.values(marks)) expect(text).not.toContain(mark);
    expect(text).not.toContain("proxy.test");
  });

  it("holds none of them, nor the field validation names, when validation fails", async () => {
    const text = await logged(server(config(), { google }), { ...markedBody, [marks.field]: "x" });
    expect(text).toContain('"outcome":"invalid"');
    for (const mark of Object.values(marks)) expect(text).not.toContain(mark);
  });
});
