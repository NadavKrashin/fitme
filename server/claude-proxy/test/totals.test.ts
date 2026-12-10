import { describe, expect, it } from "vitest";
import { countEvents, keepRecent, usageOf, writeSnapshot, type ModelUsage, type Totals } from "../src/totals";

const opus = (input: number, output: number, cache_read = 0, cache_write = 0): ModelUsage => ({
  model: "claude-opus-5-5",
  input,
  output,
  cache_read,
  cache_write,
});

describe("the daily totals", () => {
  it("count a request, its tokens, an image, a pickup and a phone under their day", () => {
    let totals = countEvents(undefined, "2026-12-10", [
      { kind: "request", feature: "tag" },
      { kind: "tokens", line: "tag", usage: opus(1000, 200, 50, 10) },
      { kind: "phone", isNew: true },
    ]);
    totals = countEvents(totals, "2026-12-10", [
      { kind: "request", feature: "tag" },
      { kind: "tokens", line: "tag", usage: opus(500, 100) },
      { kind: "request", feature: "studio" },
      { kind: "image" },
      { kind: "tokens", line: "judge", usage: opus(3000, 400) },
      { kind: "phone", isNew: false },
    ]);
    totals = countEvents(totals, "2026-12-10", [{ kind: "pickup" }]);

    expect(totals).toStrictEqual({
      "2026-12-10": {
        phones: 2,
        new_phones: 1,
        requests: { tag: 2, studio: 1 },
        tokens: {
          tag: { "claude-opus-5-5": { input: 1500, output: 300, cache_read: 50, cache_write: 10 } },
          judge: { "claude-opus-5-5": { input: 3000, output: 400, cache_read: 0, cache_write: 0 } },
        },
        images: 1,
        pickups: 1,
      },
    });
  });

  it("start a new day apart, leaving the one before as it was", () => {
    const first = countEvents(undefined, "2026-12-10", [{ kind: "request", feature: "chat" }]);
    const both = countEvents(first, "2026-12-11", [{ kind: "request", feature: "chat" }]);

    expect(both["2026-12-10"].requests).toStrictEqual({ chat: 1 });
    expect(both["2026-12-11"].requests).toStrictEqual({ chat: 1 });
    expect(first["2026-12-11"]).toBeUndefined();
  });

  it("keep each model that answered apart", () => {
    const totals = countEvents(undefined, "2026-12-10", [
      { kind: "tokens", line: "stylist", usage: opus(100, 10) },
      { kind: "tokens", line: "stylist", usage: { ...opus(80, 20), model: "claude-opus-5" } },
    ]);

    expect(Object.keys(totals["2026-12-10"].tokens.stylist ?? {}).sort()).toEqual(["claude-opus-5", "claude-opus-5-5"]);
  });

  it("drop days older than 90", () => {
    const day = (date: string): Totals => countEvents(undefined, date, [{ kind: "image" }]);
    const totals = { ...day("2026-09-11"), ...day("2026-09-12"), ...day("2026-12-10") };

    expect(Object.keys(keepRecent(totals, "2026-12-10")).sort()).toEqual(["2026-09-12", "2026-12-10"]);
  });
});

describe("a reply's usage", () => {
  it("is the top-level usage under the model that answered", () => {
    const reply = {
      model: "claude-opus-5-5",
      usage: { input_tokens: 1200, output_tokens: 300, cache_read_input_tokens: 40, cache_creation_input_tokens: 5 },
    };

    expect(usageOf(reply)).toStrictEqual([opus(1200, 300, 40, 5)]);
  });

  it("is each attempt's when a fallback model served it: the top level is only the last", () => {
    const reply = {
      model: "claude-opus-5",
      usage: {
        input_tokens: 412,
        output_tokens: 264,
        cache_read_input_tokens: 0,
        cache_creation_input_tokens: 0,
        iterations: [
          { type: "message", model: "claude-opus-5-5", input_tokens: 535, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
          { type: "fallback_message", model: "claude-opus-5", input_tokens: 412, output_tokens: 264, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 },
        ],
      },
    };

    expect(usageOf(reply)).toStrictEqual([opus(535, 0), { ...opus(412, 264), model: "claude-opus-5" }]);
  });

  it("is nothing for a reply without usage, as an error's", () => {
    expect(usageOf({ type: "error", error: { type: "overloaded_error" } })).toStrictEqual([]);
    expect(usageOf(null)).toStrictEqual([]);
  });

  it("counts missing cache fields as none", () => {
    expect(usageOf({ model: "claude-opus-5-5", usage: { input_tokens: 10, output_tokens: 2 } })).toStrictEqual([opus(10, 2)]);
  });
});

describe("the snapshot", () => {
  it("is written to KV with when it was written, without the days past keeping", async () => {
    let kept: Totals = {
      ...countEvents(undefined, "2026-08-01", [{ kind: "image" }]),
      ...countEvents(undefined, "2026-12-10", [{ kind: "request", feature: "bag" }]),
    };
    const daily = {
      snapshot: async (today: string) => {
        kept = keepRecent(kept, today);
        return kept;
      },
    };
    const written = new Map<string, string>();

    await writeSnapshot(daily, { put: async (key, value) => void written.set(key, value) }, new Date("2026-12-10T13:00:00Z"));

    expect(JSON.parse(written.get("totals") ?? "null")).toStrictEqual({
      written_at: "2026-12-10T13:00:00.000Z",
      days: { "2026-12-10": countEvents(undefined, "2026-12-10", [{ kind: "request", feature: "bag" }])["2026-12-10"] },
    });
    expect(Object.keys(kept)).toEqual(["2026-12-10"]);
  });
});

describe("a phone's day", () => {
  it("only moves forward: a request that finishes late can't count the phone twice", async () => {
    const { DeviceRules } = await import("../src/device");
    let record: import("../src/ledger").DeviceRecord | undefined = { counter: 0, month: "2026-12", used: {} };
    const rules = new DeviceRules(
      { get: async () => record, put: async (next) => void (record = next) },
      {},
      null,
    );

    expect(await rules.markSeen("2026-12-11")).toBe("new");
    expect(await rules.markSeen("2026-12-10")).toBeNull();
    expect(record?.seenDay).toBe("2026-12-11");
    expect(await rules.markSeen("2026-12-11")).toBeNull();
    expect(await rules.markSeen("2026-12-12")).toBe("returning");
  });
});
