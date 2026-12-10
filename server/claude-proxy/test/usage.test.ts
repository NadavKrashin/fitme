import { describe, expect, it } from "vitest";
import { IMAGE_PRICE, PRICES, readSnapshot, report } from "../../../scripts/usage.mjs";

// `make usage`: the report printed from a saved snapshot.

const opus = (input: number, output: number) => ({ "claude-opus-5-5": { input, output, cache_read: 0, cache_write: 0 } });

const snapshot = {
  written_at: "2026-12-10T13:00:00.000Z",
  days: {
    "2026-11-30": { phones: 1, new_phones: 0, requests: { bag: 2 }, tokens: { bag: opus(250_000, 0) }, images: 0, pickups: 0 },
    "2026-12-09": {
      phones: 1,
      new_phones: 1,
      requests: { chat: 1 },
      tokens: { chat: { "claude-mystery-9": { input: 1000, output: 10, cache_read: 0, cache_write: 0 } } },
      images: 0,
      pickups: 0,
    },
    "2026-12-10": {
      phones: 2,
      new_phones: 1,
      requests: { tag: 3, studio: 1 },
      tokens: { tag: opus(1_000_000, 100_000), judge: opus(500_000, 50_000) },
      images: 1,
      pickups: 1,
    },
  },
};

/** The cells of the line that starts with `label`. */
function cells(text: string, label: string): string[] {
  const line = text.split("\n").find((candidate) => candidate.startsWith(label));
  if (!line) throw new Error(`No line for ${label} in:\n${text}`);
  return line.slice(label.length).trim().split(/\s+/);
}

describe("the usage report", () => {
  it("prices from the page, with the image at the owner's figure", () => {
    expect(PRICES["claude-opus-5-5"]).toStrictEqual({ input: 4, output: 20, cache_read: 0.2, cache_write: 5 });
    expect(IMAGE_PRICE).toBe(0.04);
  });

  it("prints each day, newest first, with its cost", () => {
    const text = report(snapshot, "production");

    // Phones, new, tag stylist bag chat studio, tokens in, out, images, pickups, cost.
    expect(cells(text, "2026-12-10")).toEqual(["2", "1", "3", "0", "0", "0", "1", "1500000", "150000", "1", "1", "9.04"]);
    expect(cells(text, "2026-12-09")).toEqual(["1", "1", "0", "0", "0", "1", "0", "1000", "10", "0", "0", "0.00*"]);
    expect(text.indexOf("2026-12-10")).toBeLessThan(text.indexOf("2026-12-09"));
  });

  it("sums this month and the last, phones as phone-days", () => {
    const text = report(snapshot, "production");

    expect(text).toContain("phone-days");
    expect(cells(text, "This month 2026-12")).toEqual(["3", "2", "3", "0", "0", "1", "1", "1501000", "150010", "1", "1", "9.04*"]);
    expect(cells(text, "Last month 2026-11")).toEqual(["1", "0", "0", "0", "2", "0", "0", "250000", "0", "0", "0", "1.00"]);
  });

  it("says when it was written, that the cost is an estimate, and which models have no price", () => {
    const text = report(snapshot, "staging");

    expect(text).toContain("staging");
    expect(text).toContain("2026-12-10T13:00:00.000Z");
    expect(text).toMatch(/estimate/);
    expect(text).toContain("This month 2026-12, claude-mystery-9: 1000 in, 10 out (no price)");
  });

  it("sums this month by feature: the studio with its judge and images, and a total equal to the month's", () => {
    const text = report(snapshot, "production");
    const byFeature = text.slice(text.indexOf("This month by feature"));

    // Requests, tokens in, tokens out, cost.
    expect(cells(byFeature, "tag")).toEqual(["3", "1000000", "100000", "6.00"]);
    expect(cells(byFeature, "stylist")).toEqual(["0", "0", "0", "0.00"]);
    expect(cells(byFeature, "bag")).toEqual(["0", "0", "0", "0.00"]);
    expect(cells(byFeature, "chat")).toEqual(["1", "1000", "10", "0.00*"]);
    expect(cells(byFeature, "studio")).toEqual(["1", "500000", "50000", "3.04"]);
    expect(cells(byFeature, "Total")).toEqual(["5", "1501000", "150010", "9.04*"]);
    expect(cells(text, "This month 2026-12").at(-1)).toBe("9.04*");
    expect(byFeature).toMatch(/studio.*judge.*images/i);
  });

  it("lists a model with no price under each month it was used in", () => {
    const mystery = { "claude-mystery-9": { input: 2000, output: 20, cache_read: 0, cache_write: 0 } };
    const november = { ...snapshot.days["2026-11-30"], tokens: { bag: { ...opus(250_000, 0), ...mystery } } };
    const text = report({ ...snapshot, days: { ...snapshot.days, "2026-11-30": november } }, "production");

    expect(text).toContain("This month 2026-12, claude-mystery-9: 1000 in, 10 out (no price)");
    expect(text).toContain("Last month 2026-11, claude-mystery-9: 2000 in, 20 out (no price)");
    expect(cells(text, "Last month 2026-11").at(-1)).toBe("1.00*");
  });
  it("is one plain line with no data yet", () => {
    expect(report(null, "production").split("\n")).toHaveLength(1);
    const empty = report({ written_at: "2026-12-10T13:00:00.000Z", days: {} }, "production");
    expect(empty.split("\n")).toHaveLength(1);
    expect(empty).toContain("No AI use recorded on production yet (checked 2026-12-10T13:00:00.000Z");
    expect(report(null, "production")).toContain("the proxy writes them hourly once it's deployed");
  });
});

describe("reading the snapshot", () => {
  type Run = (args: string[]) => string;
  const totals = JSON.stringify(snapshot);
  const failed = (output: string) =>
    Object.assign(new Error("Command failed: npx wrangler"), { stdout: "", stderr: output });

  /** wrangler as `make usage` calls it: `list` and `get` answered in turn, every call recorded. */
  function wrangler(list: () => string, get: () => string = () => totals) {
    const calls: string[][] = [];
    const run: Run = (args) => {
      calls.push(args);
      return args.includes("list") ? list() : get();
    };
    return { calls, run };
  }

  it("lists the key first, then reads it, past Node's warnings", () => {
    const fake = wrangler(() => '(node:1) ExperimentalWarning: something\n[\n  { "name": "totals" }\n]\n');

    expect(readSnapshot("staging", fake.run)).toStrictEqual(snapshot);
    expect(fake.calls).toStrictEqual([
      ["wrangler", "kv", "key", "list", "--binding", "STATS", "--env", "staging", "--remote", "--prefix", "totals"],
      ["wrangler", "kv", "key", "get", "totals", "--binding", "STATS", "--env", "staging", "--remote"],
    ]);
  });

  it("is nothing yet when the key isn't listed, without reading it", () => {
    const fake = wrangler(() => "[]");

    expect(readSnapshot("production", fake.run)).toBeNull();
    expect(fake.calls).toHaveLength(1);
  });

  it("fails with wrangler's output when the list fails", () => {
    const fake = wrangler(() => {
      throw failed("You are not authenticated. Please run `wrangler login`.");
    });

    expect(() => readSnapshot("production", fake.run)).toThrow(/not authenticated/);
  });

  it("fails when the listed key can't be read, a 404 included", () => {
    const missing = "Failed to fetch .../storage/kv/namespaces/abc/values/totals - 404: Not Found";
    const fake = wrangler(
      () => '[{ "name": "totals" }]',
      () => {
        throw failed(missing);
      },
    );

    expect(() => readSnapshot("production", fake.run)).toThrow(/404: Not Found/);
  });
});
