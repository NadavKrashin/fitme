import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { verifyAttestation } from "../src/attest";
import {
  drawingLimitMs,
  heldMissWindowMs,
  holdKey,
  markerLifetimeMs,
  receiptWaitMs,
  ReceiptWaiters,
  studioDigest,
  studioDeadlineMs,
  type AttemptMarker,
  type AttemptStore,
} from "../src/attempt";
import { DeviceRules } from "../src/device";
import { handle, type Config, type Dependencies } from "../src/handler";
import { takeDailyImage, type DailyImages, type DeviceRecord } from "../src/ledger";
import type { GoogleReply } from "../src/studio";
import { assertion, fakeApple, fakeDevice, type FakeApple } from "./fakeAppAttest";

// A studio photo the phone didn't confirm is held, and the same attempt asks for it again at no cost.

const appId = "4ARX779852.io.github.nadavkrashin.fitme";
const installId = "6F9619FF-8B86-D011-B42D-00CF4FC964FF";
const device = `install:${installId}`;
const attempt = "0E6A41C2-6D8B-4A55-9C1E-2B7D3F4A5B6C";
const photo = "/9j/4AAQSkZJRgABAQAAAQABAAD" + "A".repeat(400);
const drawing = "/9j/drawnStudioPhoto" + "B".repeat(100);
const drew: GoogleReply = { ok: true, image: { data: drawing, mimeType: "image/jpeg" } };
const asked = { image: photo, background: "white", category: "top", name: "Navy tee", neckline: "crew", check: true };

function config(overrides: Partial<Config> = {}): Config {
  return {
    appIds: [appId],
    attestEnvironments: ["production"],
    allowedModels: ["claude-opus-5-5"],
    allowance: { studio: 5 },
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

function judged(verdict: unknown) {
  return { message: { stop_reason: "end_turn", content: [{ type: "text", text: JSON.stringify(verdict) }] }, tokens: 1500 };
}

let apple: FakeApple;
beforeAll(async () => {
  apple = await fakeApple();
});

/**
 * The real device rules over memory, with each device's markers and receipt waiters kept between calls as the
 * Durable Object keeps them; Google, the judge and the hold faked. The receipt wait's time is up only when a test says.
 */
function server(
  settings: Config,
  {
    google = async () => drew,
    judge = async () => judged({ same: true, problems: [] }),
    hold,
  }: {
    google?: Dependencies["callStudio"];
    judge?: Dependencies["callJudge"];
    hold?: Partial<NonNullable<Dependencies["attempts"]>["hold"]>;
  } = {},
) {
  const records = new Map<string, DeviceRecord>();
  const markers = new Map<string, Map<string, AttemptMarker>>();
  const alarms = new Map<string, number>();
  const waiters = new Map<string, ReceiptWaiters>();
  const held = new Map<string, { value: string; ttl: number }>();
  const work: Promise<unknown>[] = [];
  const pendingSleeps: Array<() => void> = [];
  const sleptMs: number[] = [];
  const sleepListeners: Array<() => void> = [];
  let slept = 0;
  const sleep = (ms: number) =>
    new Promise<void>((resolve) => {
      sleptMs.push(ms);
      pendingSleeps.push(resolve);
      slept += 1;
      sleepListeners.splice(0).forEach((listener) => listener());
    });
  let images: DailyImages | undefined;
  const state = { underCap: true, ms: Date.parse("2026-12-10T12:00:00Z") };

  const attemptStore = (name: string): AttemptStore => {
    const own = markers.get(name) ?? new Map<string, AttemptMarker>();
    markers.set(name, own);
    return {
      marker: async (id) => own.get(id),
      write: async ({ record, attempt: id, marker }) => {
        if (record) records.set(name, record);
        if (marker) own.set(id, marker);
        else own.delete(id);
      },
      markers: async () => [...own],
      remove: async (ids) => ids.forEach((id) => own.delete(id)),
      armAlarm: async (at) => {
        const current = alarms.get(name);
        if (current === undefined || current > at) alarms.set(name, at);
      },
    };
  };
  const rules = (name: string) => {
    if (!waiters.has(name)) waiters.set(name, new ReceiptWaiters(sleep));
    return new DeviceRules(
      { get: async () => records.get(name), put: async (record) => void records.set(name, record) },
      settings.allowance,
      settings.unattestedAllowance,
      () => new Date(state.ms),
      { store: attemptStore(name), receipts: waiters.get(name)! },
    );
  };
  const deps: Dependencies = {
    config: settings,
    device: rules,
    underDailyCap: async () => state.underCap,
    addTokens: async () => {},
    verifyAttestation: (keyId, attestation, challenge) =>
      verifyAttestation({ keyId, attestation, challenge, appId, environments: ["production"], rootPem: apple.rootPem }),
    callClaude: vi.fn(async () => ({ status: 200, body: {}, tokens: 0 })),
    takeDailyImage: async () => {
      const taken = takeDailyImage(images, settings.dailyImageCap, new Date(state.ms));
      if (taken) images = taken;
      return taken?.day ?? null;
    },
    returnDailyImage: async () => {
      if (images) images = { ...images, images: images.images - 1 };
    },
    callStudio: vi.fn(google),
    callJudge: vi.fn(judge),
    now: () => state.ms,
    attempts: {
      hold: {
        put: hold?.put ?? (async (key, value, ttl) => void held.set(key, { value, ttl })),
        get: hold?.get ?? (async (key) => held.get(key)?.value ?? null),
        delete: hold?.delete ?? (async (key) => void held.delete(key)),
      },
      holdHours: 24,
      waitUntil: (promise) => void work.push(promise),
    },
  };
  return {
    deps,
    state,
    held,
    alarms,
    work,
    rules,
    fetch: (request: Request) => handle(request, deps),
    used: (name = device) => records.get(name)?.used.studio ?? 0,
    imagesToday: () => images?.images ?? 0,
    marker: (id = attempt, name = device) => markers.get(name)?.get(id),
    /** Until the `count`-th wait for a receipt has started. */
    async untilWaiting(count = 1) {
      while (slept < count) await new Promise<void>((resolve) => sleepListeners.push(resolve));
    },
    /** Every wait for a receipt ends without one. */
    timeUp: () => pendingSleeps.splice(0).forEach((resolve) => resolve()),
    /** The work after every reply so far, done. */
    async afterReplies() {
      for (let done = 0; done < work.length; done = work.length) await Promise.all(work);
    },
    get slept() {
      return slept;
    },
    sleptMs,
  };
}

function post(body: unknown, init: { signal?: AbortSignal; headers?: Record<string, string> } = {}) {
  return new Request("https://proxy.test/v1/studio", {
    method: "POST",
    headers: { "content-type": "application/json", "x-fitme-install-id": installId, ...init.headers },
    body: JSON.stringify(body),
    signal: init.signal,
  });
}

function receipt(id = attempt, headers: Record<string, string> = { "x-fitme-install-id": installId }) {
  return new Request("https://proxy.test/v1/studio/received", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify({ attempt: id }),
  });
}

async function errorType(response: Response): Promise<string> {
  return ((await response.json()) as { error: { type: string } }).error.type;
}

/** A fake Google that says when it's asked, and draws once the test lets it. */
function heldGoogle() {
  let open: () => void = () => {};
  let asked: () => void = () => {};
  const opened = new Promise<void>((resolve) => (open = resolve));
  const wasAsked = new Promise<void>((resolve) => (asked = resolve));
  const google: Dependencies["callStudio"] = async () => {
    asked();
    await opened;
    return drew;
  };
  return { google, wasAsked, open };
}

/** The first ask for `attempt`, left unconfirmed: its drawing ends in the hold. */
async function heldDrawing(proxy: ReturnType<typeof server>, body: unknown = { ...asked, attempt }) {
  const first = await proxy.fetch(post(body));
  expect(first.status).toBe(200);
  const text = await first.text();
  await proxy.untilWaiting();
  proxy.timeUp();
  await proxy.afterReplies();
  return text;
}

let logged: unknown[][];
beforeEach(() => {
  logged = [];
  vi.spyOn(console, "log").mockImplementation((...args: unknown[]) => void logged.push(args));
});
afterEach(() => vi.restoreAllMocks());

describe("a studio photo with an attempt", () => {
  it("without an attempt: as before, nothing held and no marker", async () => {
    const proxy = server(config());
    const response = await proxy.fetch(post(asked));

    expect(response.status).toBe(200);
    expect(proxy.used()).toBe(1);
    expect(proxy.work).toHaveLength(0);
    expect(proxy.held.size).toBe(0);
    expect(proxy.marker()).toBeUndefined();
  });

  it("is drawn once, with one use; a receipt in time leaves nothing held and the attempt done", async () => {
    const proxy = server(config());
    const response = await proxy.fetch(post({ ...asked, attempt }));

    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({
      image: drawing,
      mime_type: "image/jpeg",
      verdict: { same: true, problems: [] },
    });
    expect(proxy.used()).toBe(1);
    expect(proxy.deps.callStudio).toHaveBeenCalledTimes(1);
    expect(proxy.marker()?.state).toBe("drawing");

    await proxy.untilWaiting();
    expect((await proxy.fetch(receipt())).status).toBe(200);
    await proxy.afterReplies();

    expect(proxy.held.size).toBe(0);
    expect(proxy.marker()?.state).toBe("done");
    expect(proxy.marker()).not.toHaveProperty("digest");
    expect(logged.at(-1)).toStrictEqual([{ event: "studio_receipt", outcome: "received", wait_ms: 0 }]);
  });

  it("without a receipt is held for the hours set, served again for free, and gone once received", async () => {
    const proxy = server(config());
    const first = await heldDrawing(proxy);
    const [stored] = [...proxy.held.values()];
    expect(stored).toEqual({ value: first, ttl: 24 * 3600 });
    expect(proxy.marker()?.state).toBe("held");

    const again = await proxy.fetch(post({ ...asked, attempt }));
    expect(again.status).toBe(200);
    expect(await again.text()).toBe(first);
    expect(proxy.used()).toBe(1);
    expect(proxy.imagesToday()).toBe(1);
    expect(proxy.deps.callStudio).toHaveBeenCalledTimes(1);
    expect(proxy.deps.callJudge).toHaveBeenCalledTimes(1);
    expect(logged.at(-1)?.[0]).toMatchObject({ event: "studio", outcome: "held" });

    expect((await proxy.fetch(receipt())).status).toBe(200);
    await proxy.afterReplies();
    expect(proxy.held.size).toBe(0);
    expect(proxy.marker()?.state).toBe("done");

    const gone = await proxy.fetch(post({ ...asked, attempt }));
    expect(gone.status).toBe(410);
    expect(await errorType(gone)).toBe("attempt_gone");
    expect(proxy.used()).toBe(1);
  });

  it("is held at once, without waiting, when the phone was gone before the reply", async () => {
    const proxy = server(config());
    const phone = new AbortController();
    proxy.deps.callStudio = vi.fn(async () => {
      phone.abort();
      return drew;
    });
    const response = await proxy.fetch(post({ ...asked, attempt }, { signal: phone.signal }));
    await proxy.afterReplies();

    expect(proxy.slept).toBe(0);
    expect([...proxy.held.values()].map((held) => held.value)).toEqual([await response.text()]);
    expect(proxy.marker()?.state).toBe("held");
  });

  it("asked twice at once: one drawing and one use, the other told it's in progress", async () => {
    const google = heldGoogle();
    const proxy = server(config(), { google: google.google });
    const first = proxy.fetch(post({ ...asked, attempt }));
    // Once the first is drawing: the Durable Object serializes the two steps, which this fake doesn't.
    await google.wasAsked;
    const second = await proxy.fetch(post({ ...asked, attempt }));
    google.open();

    expect((await first).status).toBe(200);
    expect(second.status).toBe(409);
    expect(await errorType(second)).toBe("studio_in_progress");
    expect(proxy.used()).toBe(1);
    expect(proxy.deps.callStudio).toHaveBeenCalledTimes(1);
  });

  it("asked again during the wait for the receipt, after a drawing that took the whole deadline: in progress, then the held reply", async () => {
    const proxy = server(config(), {
      google: async () => {
        proxy.state.ms += studioDeadlineMs;
        return drew;
      },
    });
    const started = proxy.state.ms;
    const first = await (await proxy.fetch(post({ ...asked, attempt }))).text();
    await proxy.untilWaiting();
    proxy.state.ms = started + studioDeadlineMs + receiptWaitMs - 1;

    const during = await proxy.fetch(post({ ...asked, attempt }));
    expect(during.status).toBe(409);
    expect(await errorType(during)).toBe("studio_in_progress");

    proxy.timeUp();
    await proxy.afterReplies();
    const after = await proxy.fetch(post({ ...asked, attempt }));
    expect(after.status).toBe(200);
    expect(await after.text()).toBe(first);
    expect(proxy.used()).toBe(1);
  });

  it.each([
    ["image", { image: photo + "C" }],
    ["background", { background: "lightGray" }],
    ["name", { name: "Black tee" }],
    ["neckline", { neckline: "vee" }],
    ["check", { check: false }],
  ])("refuses the same attempt with another %s, taking no use", async (_, changed) => {
    const proxy = server(config());
    await heldDrawing(proxy);

    const other = await proxy.fetch(post({ ...asked, ...changed, attempt }));
    expect(other.status).toBe(409);
    expect(await errorType(other)).toBe("attempt_mismatch");
    expect(proxy.used()).toBe(1);
    expect(proxy.deps.callStudio).toHaveBeenCalledTimes(1);
  });

  it("gives the use and today's image back when Google fails, and the same attempt can draw again", async () => {
    let fails = true;
    const proxy = server(config(), {
      google: async () => (fails ? { ok: false, failure: "no_image" } : drew),
    });
    expect((await proxy.fetch(post({ ...asked, attempt }))).status).toBe(502);
    expect(proxy.used()).toBe(0);
    expect(proxy.imagesToday()).toBe(0);
    expect(proxy.marker()).toBeUndefined();

    fails = false;
    expect((await proxy.fetch(post({ ...asked, attempt }))).status).toBe(200);
    expect(proxy.used()).toBe(1);
  });

  it("gives the use back and removes the marker when today's images are spent", async () => {
    const proxy = server(config({ dailyImageCap: 0 }));
    const response = await proxy.fetch(post({ ...asked, attempt }));

    expect(response.status).toBe(503);
    expect(await errorType(response)).toBe("daily_cap");
    expect(proxy.used()).toBe(0);
    expect(proxy.marker()).toBeUndefined();
  });

  it("never draws again an attempt whose drawing was started too long ago", async () => {
    const google = heldGoogle();
    const proxy = server(config(), { google: google.google });
    const first = proxy.fetch(post({ ...asked, attempt }));
    await google.wasAsked;
    proxy.state.ms += drawingLimitMs;

    const late = await proxy.fetch(post({ ...asked, attempt }));
    expect(late.status).toBe(410);
    expect(await errorType(late)).toBe("attempt_gone");
    expect(proxy.used()).toBe(1);
    google.open();
    await first;
    expect(proxy.deps.callStudio).toHaveBeenCalledTimes(1);
  });

  it("serves a held drawing while paused and past both of today's caps", async () => {
    const proxy = server(config());
    const first = await heldDrawing(proxy);
    proxy.deps.config.paused = true;
    proxy.deps.config.dailyImageCap = 0;
    proxy.state.underCap = false;

    const again = await proxy.fetch(post({ ...asked, attempt }));
    expect(again.status).toBe(200);
    expect(await again.text()).toBe(first);
    expect(proxy.used()).toBe(1);
  });

  it("while paused, starts no new attempt and takes nothing", async () => {
    const proxy = server(config({ paused: true }));
    const response = await proxy.fetch(post({ ...asked, attempt }));

    expect(response.status).toBe(503);
    expect(await errorType(response)).toBe("ai_paused");
    expect(proxy.used()).toBe(0);
    expect(proxy.marker()).toBeUndefined();
  });

  it("holds a drawing the judge rejected, and serves it again as rejected", async () => {
    const proxy = server(config(), { judge: async () => judged({ same: false, problems: ["color"] }) });
    await heldDrawing(proxy);

    const again = await proxy.fetch(post({ ...asked, attempt }));
    expect(await again.json()).toMatchObject({ verdict: { same: false, problems: ["color"] } });
    expect(proxy.deps.callJudge).toHaveBeenCalledTimes(1);
  });

  it("doesn't hold a reply over 8 MB, and ends the attempt", async () => {
    const big: GoogleReply = { ok: true, image: { data: "/9j/" + "B".repeat(8_000_000), mimeType: "image/jpeg" } };
    const proxy = server(config(), { google: async () => big });
    await heldDrawing(proxy);

    expect(proxy.held.size).toBe(0);
    expect(proxy.marker()?.state).toBe("done");
    expect(logged.at(-1)).toStrictEqual([{ event: "studio_receipt", outcome: "too_large", wait_ms: 0 }]);
  });

  it("answers gone, and ends the attempt, once the held drawing has expired", async () => {
    const proxy = server(config());
    await heldDrawing(proxy);
    proxy.held.clear();
    proxy.state.ms += 24 * 60 * 60 * 1000;

    const late = await proxy.fetch(post({ ...asked, attempt }));
    expect(late.status).toBe(410);
    expect(await errorType(late)).toBe("attempt_gone");
    expect(proxy.marker()?.state).toBe("done");
    expect(proxy.used()).toBe(1);
  });

  it("waits 20 s for the receipt, keeping 10 of the 30 s Cloudflare allows after the reply for storing", async () => {
    const proxy = server(config());
    await heldDrawing(proxy);

    expect(proxy.sleptMs).toEqual([20_000]);
  });

  it("isn't gone when the hold misses right after storing: in progress, then served once it shows", async () => {
    let visible = false;
    const proxy = server(config());
    const first = await heldDrawing(proxy);
    const stored = new Map(proxy.held);
    // Another Cloudflare location, before the write reaches it.
    proxy.deps.attempts!.hold.get = async (key) => (visible ? (stored.get(key)?.value ?? null) : null);
    proxy.state.ms += heldMissWindowMs - 1;

    const early = await proxy.fetch(post({ ...asked, attempt }));
    expect(early.status).toBe(409);
    expect(await errorType(early)).toBe("studio_in_progress");
    expect(proxy.marker()?.state).toBe("held");

    visible = true;
    const later = await proxy.fetch(post({ ...asked, attempt }));
    expect(later.status).toBe(200);
    expect(await later.text()).toBe(first);
    expect(proxy.used()).toBe(1);
  });

  it("is gone when the hold misses after that window", async () => {
    const proxy = server(config());
    await heldDrawing(proxy);
    proxy.held.clear();
    proxy.state.ms += heldMissWindowMs;

    const late = await proxy.fetch(post({ ...asked, attempt }));
    expect(late.status).toBe(410);
    expect(proxy.marker()?.state).toBe("done");
  });

  it("holds the reply when the wait for the receipt itself fails", async () => {
    const proxy = server(config());
    const device = proxy.deps.device;
    proxy.deps.device = (name) => {
      const ledger = device(name);
      ledger.awaitReceipt = async () => {
        throw new Error("The Durable Object was reset.");
      };
      return ledger;
    };
    const response = await proxy.fetch(post({ ...asked, attempt }));
    await proxy.afterReplies();

    expect([...proxy.held.values()].map((held) => held.value)).toEqual([await response.text()]);
    expect(proxy.marker()?.state).toBe("held");
    expect(logged.at(-1)).toStrictEqual([{ event: "studio_receipt", outcome: "stored", wait_ms: 0 }]);
  });

  it("gives the claim back when taking today's image throws, and still ends as an error", async () => {
    const proxy = server(config());
    proxy.deps.takeDailyImage = async () => {
      throw new Error("The daily ledger is unavailable.");
    };

    await expect(proxy.fetch(post({ ...asked, attempt }))).rejects.toThrow();
    expect(proxy.marker()).toBeUndefined();
    expect(proxy.used()).toBe(0);
    expect(logged.at(-1)?.[0]).toMatchObject({ event: "studio", outcome: "error" });
  });

  it("keys the hold by a hash that names neither the device nor the attempt", async () => {
    const proxy = server(config());
    await heldDrawing(proxy);
    const [key] = [...proxy.held.keys()];

    expect(key).toBe(await holdKey(device, attempt));
    expect(key).not.toContain(installId);
    expect(key).not.toContain(attempt);
    expect(key.toLowerCase()).not.toContain(attempt.toLowerCase());
  });

  it("logs no attempt, digest, device or key in any record", async () => {
    const proxy = server(config());
    await heldDrawing(proxy);
    await proxy.fetch(post({ ...asked, attempt }));
    await proxy.fetch(receipt());
    await proxy.afterReplies();

    expect(logged.map((call) => call[0])).toStrictEqual([
      {
        event: "studio",
        outcome: "same",
        category: "top",
        background: "white",
        neckline: "crew",
        has_name: true,
        google_ms: 0,
        judge_ms: 0,
        judge_tokens: 1500,
        total_ms: 0,
      },
      { event: "studio_receipt", outcome: "stored", wait_ms: 0 },
      { event: "studio", outcome: "held", category: "top", background: "white", neckline: "crew", has_name: true, total_ms: 0 },
      { event: "studio_receipt", outcome: "received", wait_ms: 0 },
    ]);
    const text = JSON.stringify(logged).toLowerCase();
    const digest = await studioDigest(
      { image: photo, background: "white", category: "top", name: "Navy tee", neckline: "crew" },
      true,
    );
    for (const secret of [attempt, installId, digest, await holdKey(device, attempt)]) {
      expect(text).not.toContain(secret.toLowerCase());
    }
  });

  it("keeps the reply and its record when the work after it fails", async () => {
    const proxy = server(config(), {
      hold: {
        put: async () => {
          throw new Error(`KV is down for ${attempt}`);
        },
      },
    });
    const response = await proxy.fetch(post({ ...asked, attempt }));
    await proxy.untilWaiting();
    proxy.timeUp();
    await proxy.afterReplies();

    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ image: drawing });
    expect(logged.map((call) => call[0])).toStrictEqual([
      expect.objectContaining({ event: "studio", outcome: "same" }),
      { event: "studio_receipt", outcome: "store_failed", wait_ms: 0 },
    ]);
  });
});

describe("the phone's receipt", () => {
  it("takes no use, answers 200 for an attempt it doesn't know, and again for one it knows", async () => {
    const proxy = server(config());
    await heldDrawing(proxy);

    expect((await proxy.fetch(receipt("11111111-2222-4333-8444-555555555555"))).status).toBe(200);
    expect((await proxy.fetch(receipt())).status).toBe(200);
    expect((await proxy.fetch(receipt())).status).toBe(200);
    expect(proxy.used()).toBe(1);
    expect(proxy.held.size).toBe(0);
  });

  it("is refused when its signature was used before", async () => {
    const proxy = server(config());
    const { challenge } = (await (await proxy.fetch(new Request("https://proxy.test/v1/attest/challenge"))).json()) as {
      challenge: string;
    };
    const phone = await fakeDevice(apple, { appId, challenge: Uint8Array.from(atob(challenge), (c) => c.charCodeAt(0)) });
    const attested = await proxy.fetch(
      new Request("https://proxy.test/v1/attest", {
        method: "POST",
        body: JSON.stringify({ keyId: phone.keyId, attestation: btoa(String.fromCharCode(...phone.attestation)), challenge }),
      }),
    );
    expect(attested.status).toBe(204);
    const body = new TextEncoder().encode(JSON.stringify({ attempt }));
    const headers = { "x-fitme-key-id": phone.keyId, "x-fitme-assertion": await assertion(phone, appId, 1, body) };

    expect((await proxy.fetch(receipt(attempt, headers))).status).toBe(200);
    const replayed = await proxy.fetch(receipt(attempt, headers));
    expect(replayed.status).toBe(409);
    expect(await errorType(replayed)).toBe("assertion_replayed");
    expect(proxy.used(`key:${phone.keyId}`)).toBe(0);
  });
});

describe("attempt markers", () => {
  it("change only for the request that made them: another claim's refund or write does nothing", async () => {
    const google = heldGoogle();
    const proxy = server(config(), { google: google.google });
    const first = proxy.fetch(post({ ...asked, attempt }));
    await google.wasAsked;
    const ledger = proxy.rules(device);

    expect(await ledger.abandonStudio(attempt, "another claim")).toBe(false);
    expect(await ledger.settleStudio(attempt, "another claim", "drawing", "held")).toBe(false);
    expect(proxy.marker()?.state).toBe("drawing");
    expect(proxy.used()).toBe(1);
    google.open();
    await first;
  });

  it("are removed by the alarm after seven days, and a done one keeps no digest", async () => {
    const proxy = server(config());
    const started = proxy.state.ms;
    await proxy.fetch(post({ ...asked, attempt }));
    await proxy.untilWaiting();
    await proxy.fetch(receipt());
    await proxy.afterReplies();
    expect(proxy.marker()).toEqual({ state: "done", at: started, claim: expect.any(String) });
    expect(proxy.alarms.get(device)).toBe(started + markerLifetimeMs);

    proxy.state.ms = started + markerLifetimeMs - 1;
    await proxy.rules(device).sweep();
    expect(proxy.marker()).toBeDefined();

    proxy.state.ms = started + markerLifetimeMs;
    await proxy.rules(device).sweep();
    expect(proxy.marker()).toBeUndefined();
    await proxy.rules(device).sweep();
  });
});
