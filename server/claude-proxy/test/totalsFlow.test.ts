import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ReceiptWaiters, type AttemptMarker, type AttemptStore } from "../src/attempt";
import { DeviceRules } from "../src/device";
import { handle, judgeTokensIfFailed, type Config, type Dependencies } from "../src/handler";
import type { DeviceRecord } from "../src/ledger";
import type { GoogleReply } from "../src/studio";
import { countEvents, type Totals, type TotalsEvent } from "../src/totals";

// What the proxy counts toward the daily totals, request by request, through the handler.

const installId = "6F9619FF-8B86-D011-B42D-00CF4FC964FF";
const otherInstall = "7A9619FF-8B86-D011-B42D-00CF4FC964FF";
const attempt = "0E6A41C2-6D8B-4A55-9C1E-2B7D3F4A5B6C";
const photo = "/9j/4AAQSkZJRgABAQAAAQABAAD" + "A".repeat(400);
const drew: GoogleReply = { ok: true, image: { data: "/9j/drawn" + "B".repeat(100), mimeType: "image/jpeg" } };
const asked = { image: photo, background: "white", category: "top", check: true };
const opusUsage = { input_tokens: 1200, output_tokens: 300, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 };
const claudeReply = { model: "claude-opus-5-5", content: [], usage: opusUsage };
const judgeUsage = { input_tokens: 3000, output_tokens: 200, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 };

function config(): Config {
  return {
    appIds: ["4ARX779852.io.github.nadavkrashin.fitme"],
    attestEnvironments: ["production"],
    allowedModels: ["claude-opus-5-5"],
    allowance: {},
    unattestedAllowance: { tag: 10, stylist: 10, bag: 10, chat: 10, studio: 10 },
    dailyTokenCap: 1_000_000,
    paused: false,
    challengeSecret: "test secret",
    maxBodyBytes: 4_500_000,
    dailyImageCap: 10,
    maxStudioBytes: 2_000_000,
  };
}

function judged(verdict: unknown) {
  return {
    message: { model: "claude-opus-5-5", stop_reason: "end_turn", content: [{ type: "text", text: JSON.stringify(verdict) }], usage: judgeUsage },
    tokens: 3200,
  };
}

/** The real device rules over memory, with Claude, Google, the judge and the hold faked, and the totals kept. */
function server({
  claude = async () => ({ status: 200, body: claudeReply, tokens: 1500 }),
  google = async () => drew,
  judge = async () => judged({ same: true, problems: [] }),
  count,
}: {
  claude?: Dependencies["callClaude"];
  google?: Dependencies["callStudio"];
  judge?: Dependencies["callJudge"];
  count?: (day: string, events: TotalsEvent[]) => Promise<void>;
} = {}) {
  const settings = config();
  const records = new Map<string, DeviceRecord>();
  const markers = new Map<string, Map<string, AttemptMarker>>();
  const waiters = new Map<string, ReceiptWaiters>();
  const held = new Map<string, string>();
  const work: Promise<unknown>[] = [];
  const state = { ms: Date.parse("2026-12-10T12:00:00Z"), tokens: 0, underCap: true };
  let totals: Totals = {};
  const store = (name: string): AttemptStore => {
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
      armAlarm: async () => {},
    };
  };
  const deps: Dependencies = {
    config: settings,
    device: (name) => {
      // No receipt comes in the wait: every drawing with an attempt is held.
      if (!waiters.has(name)) waiters.set(name, new ReceiptWaiters(async () => {}));
      return new DeviceRules(
        { get: async () => records.get(name), put: async (record) => void records.set(name, record) },
        settings.allowance,
        settings.unattestedAllowance,
        () => new Date(state.ms),
        { store: store(name), receipts: waiters.get(name)! },
      );
    },
    underDailyCap: async () => state.underCap,
    addTokens: async (tokens) => void (state.tokens += tokens),
    verifyAttestation: async () => {
      throw new Error("not used");
    },
    callClaude: vi.fn(claude),
    takeDailyImage: async () => "2026-12-10",
    returnDailyImage: async () => {},
    callStudio: vi.fn(google),
    callJudge: vi.fn(judge),
    now: () => state.ms,
    attempts: {
      hold: {
        put: async (key, value) => void held.set(key, value),
        get: async (key) => held.get(key) ?? null,
        delete: async (key) => void held.delete(key),
      },
      holdHours: 24,
      waitUntil: (promise) => void work.push(promise),
    },
    totals: {
      count:
        count ??
        (async (day, events) => {
          totals = countEvents(totals, day, events);
        }),
    },
  };
  return {
    deps,
    state,
    records,
    fetch: (request: Request) => handle(request, deps),
    totals: () => totals,
    today: () => totals["2026-12-10"],
    async afterReplies() {
      for (let done = 0; done < work.length; done = work.length) await Promise.all(work);
    },
  };
}

const messageBody = JSON.stringify({
  model: "claude-opus-5-5",
  max_tokens: 1000,
  system: "You are a menswear stylist.",
  messages: [{ role: "user", content: [{ type: "text", text: "Candidates: A, B" }] }],
  output_config: { effort: "medium", format: { type: "json_schema", schema: { type: "object" } } },
  fallbacks: "default",
});

function message(install = installId): Request {
  return new Request("https://proxy.test/v1/messages", {
    method: "POST",
    headers: { "content-type": "application/json", "x-fitme-feature": "stylist", "x-fitme-install-id": install },
    body: messageBody,
  });
}

function studio(body: unknown): Request {
  return new Request("https://proxy.test/v1/studio", {
    method: "POST",
    headers: { "content-type": "application/json", "x-fitme-install-id": installId },
    body: JSON.stringify(body),
  });
}

function receipt(): Request {
  return new Request("https://proxy.test/v1/studio/received", {
    method: "POST",
    headers: { "content-type": "application/json", "x-fitme-install-id": installId },
    body: JSON.stringify({ attempt }),
  });
}

const opus = (input: number, output: number) => ({
  "claude-opus-5-5": { input, output, cache_read: 0, cache_write: 0 },
});

let logged: unknown[][];
beforeEach(() => {
  logged = [];
  vi.spyOn(console, "log").mockImplementation((...args: unknown[]) => void logged.push(args));
});
afterEach(() => {
  vi.restoreAllMocks();
});

describe("a Claude request", () => {
  it("served counts a request, its tokens and its phone", async () => {
    const proxy = server();

    expect((await proxy.fetch(message())).status).toBe(200);

    expect(proxy.today()).toStrictEqual({
      phones: 1,
      new_phones: 1,
      requests: { stylist: 1 },
      tokens: { stylist: opus(1200, 300) },
      images: 0,
      pickups: 0,
    });
  });

  it("answered 429 or 5xx counts no request, and the tokens it has", async () => {
    for (const status of [429, 529]) {
      const proxy = server({ claude: async () => ({ status, body: { ...claudeReply, type: "error" }, tokens: 1500 }) });

      expect((await proxy.fetch(message())).status).toBe(status);

      expect(proxy.today()?.requests ?? {}).toStrictEqual({});
      expect(proxy.today()?.tokens).toStrictEqual({ stylist: opus(1200, 300) });
      expect(proxy.today()?.phones ?? 0).toBe(0);
    }
  });

  it("refused 400 upstream keeps its use, so it counts", async () => {
    const proxy = server({
      claude: async () => ({ status: 400, body: { type: "error", error: { type: "invalid_request_error" } }, tokens: 0 }),
    });

    expect((await proxy.fetch(message())).status).toBe(400);

    expect(proxy.today()?.requests).toStrictEqual({ stylist: 1 });
    expect(proxy.today()?.tokens).toStrictEqual({});
  });

  it("refused at the daily cap counts nothing", async () => {
    const proxy = server();
    proxy.state.underCap = false;

    expect((await proxy.fetch(message())).status).toBe(503);

    expect(proxy.totals()).toStrictEqual({});
  });

  it("that couldn't reach Claude counts nothing", async () => {
    const proxy = server({
      claude: async () => {
        throw new Error("network");
      },
    });

    expect((await proxy.fetch(message())).status).toBe(502);

    expect(proxy.totals()).toStrictEqual({});
  });
});

describe("a studio photo", () => {
  it("drawn and judged counts a request, an image and the judge's tokens", async () => {
    const proxy = server();

    expect((await proxy.fetch(studio(asked))).status).toBe(200);

    expect(proxy.today()).toStrictEqual({
      phones: 1,
      new_phones: 1,
      requests: { studio: 1 },
      tokens: { judge: opus(3000, 200) },
      images: 1,
      pickups: 0,
    });
  });

  it("Google failed to draw counts nothing", async () => {
    const proxy = server({ google: async () => ({ ok: false, failure: "no_image" }) });

    expect((await proxy.fetch(studio(asked))).status).toBe(502);

    expect(proxy.totals()).toStrictEqual({});
  });

  it("whose judge failed counts the request and the image, and only the cap gets the estimate", async () => {
    const proxy = server({
      judge: async () => {
        throw new Error("timed out");
      },
    });

    expect((await proxy.fetch(studio(asked))).status).toBe(200);

    expect(proxy.today()?.requests).toStrictEqual({ studio: 1 });
    expect(proxy.today()?.images).toBe(1);
    expect(proxy.today()?.tokens).toStrictEqual({});
    expect(proxy.state.tokens).toBe(judgeTokensIfFailed);
  });

  it("whose judge's verdict can't be read still counts the judge's tokens", async () => {
    const proxy = server({ judge: async () => ({ ...judged(null), message: { ...judged(null).message, content: [] } }) });

    expect((await proxy.fetch(studio(asked))).status).toBe(200);

    expect(proxy.today()?.tokens).toStrictEqual({ judge: opus(3000, 200) });
  });

  it("picked up from the hold and confirmed twice counts one pickup, and no second request", async () => {
    const proxy = server();
    await proxy.fetch(studio({ ...asked, attempt }));
    await proxy.afterReplies();

    expect((await proxy.fetch(studio({ ...asked, attempt }))).status).toBe(200);
    await proxy.afterReplies();
    expect((await proxy.fetch(receipt())).status).toBe(200);
    expect((await proxy.fetch(receipt())).status).toBe(200);

    expect(proxy.today()?.requests).toStrictEqual({ studio: 1 });
    expect(proxy.today()?.images).toBe(1);
    expect(proxy.today()?.pickups).toBe(1);
    expect(proxy.today()?.phones).toBe(1);
  });

  it("judged again on Staging counts a request and the judge's tokens, and no image", async () => {
    const proxy = server();
    const body = { judgeOnly: true, image: photo, drawing: drew.ok ? drew.image.data : "" };

    expect((await proxy.fetch(studio(body))).status).toBe(200);

    expect(proxy.today()?.requests).toStrictEqual({ studio: 1 });
    expect(proxy.today()?.images).toBe(0);
    expect(proxy.today()?.tokens).toStrictEqual({ judge: opus(3000, 200) });
  });
});

describe("the count", () => {
  /** A count that lands only when the test lets it, recording what it was given. */
  function heldCount() {
    const counted: TotalsEvent[][] = [];
    let release = () => {};
    const released = new Promise<void>((resolve) => (release = resolve));
    return {
      counted,
      release,
      count: async (_day: string, events: TotalsEvent[]) => {
        await released;
        counted.push(events);
      },
    };
  }

  it("doesn't hold up the judge or the reply's drawing", async () => {
    const held = heldCount();
    const proxy = server({ count: held.count });

    const replying = proxy.fetch(studio(asked));
    await vi.waitFor(() => expect(proxy.deps.callJudge).toHaveBeenCalledTimes(1));
    held.release();

    expect((await replying).status).toBe(200);
    expect(held.counted).toStrictEqual([
      [{ kind: "request", feature: "studio" }, { kind: "image" }, { kind: "phone", isNew: true }],
      [{ kind: "tokens", line: "judge", usage: { model: "claude-opus-5-5", input: 3000, output: 200, cache_read: 0, cache_write: 0 } }],
    ]);
  });

  it("doesn't hold up the judge on Staging's judge-only path either", async () => {
    const held = heldCount();
    const proxy = server({ count: held.count });
    const body = { judgeOnly: true, image: photo, drawing: drew.ok ? drew.image.data : "" };

    const replying = proxy.fetch(studio(body));
    await vi.waitFor(() => expect(proxy.deps.callJudge).toHaveBeenCalledTimes(1));
    held.release();

    expect((await replying).status).toBe(200);
    expect(held.counted[0]).toStrictEqual([{ kind: "request", feature: "studio" }, { kind: "phone", isNew: true }]);
  });
});

describe("phones", () => {
  it("count once a day each, and as new only the first time", async () => {
    const proxy = server();
    await proxy.fetch(message());
    await proxy.fetch(message());
    await proxy.fetch(message(otherInstall));
    proxy.state.ms += 24 * 3600 * 1000;
    await proxy.fetch(message());

    expect(proxy.totals()["2026-12-10"]).toMatchObject({ phones: 2, new_phones: 2 });
    expect(proxy.totals()["2026-12-11"]).toMatchObject({ phones: 1, new_phones: 0 });
  });

  it("leave nothing that names the device in the totals", async () => {
    const proxy = server();
    await proxy.fetch(message());
    await proxy.fetch(studio({ ...asked, attempt }));

    const text = JSON.stringify(proxy.totals());
    expect(text).not.toContain(installId);
    expect(text).not.toContain(attempt);
  });

  it("don't fail the request when the totals can't be counted, after the device noted the day", async () => {
    const proxy = server({
      count: async () => {
        throw new Error("The daily object was reset.");
      },
    });

    expect((await proxy.fetch(message())).status).toBe(200);
    expect(proxy.records.get(`install:${installId}`)?.seenDay).toBe("2026-12-10");
  });
});
