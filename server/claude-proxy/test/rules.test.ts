import { describe, expect, it } from "vitest";
import { checkChallenge, makeChallenge } from "../src/challenge";
import { acceptCounter, addTokens, COUNTER_WINDOW, newDevice, returnUse, takeUse, underDailyCap } from "../src/ledger";
import { validateRequest } from "../src/validate";

const models = ["claude-opus-5-5"];

/** A request shaped like the app's ClaudeClient sends. */
function request(content: unknown[], extra: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    model: "claude-opus-5-5",
    max_tokens: 16000,
    system: "You catalog clothing.",
    messages: [{ role: "user", content }],
    output_config: { effort: "low", format: { type: "json_schema", schema: { type: "object" } } },
    fallbacks: "default",
    ...extra,
  };
}
const photo = { type: "image", source: { type: "base64", media_type: "image/jpeg", data: "/9j/4AAQ" } };
const text = { type: "text", text: "Tag this." };

describe("request validation", () => {
  it("accepts what the app sends", () => {
    expect(validateRequest(request([photo, text]), "tag", models).ok).toBe(true);
    expect(validateRequest(request([text]), "stylist", models).ok).toBe(true);
  });

  it.each([
    ["another model", request([text], { model: "claude-sonnet-5-5" }), "stylist"],
    ["tools", request([text], { tools: [] }), "stylist"],
    ["streaming", request([text], { stream: true }), "stylist"],
    ["too many tokens", request([text], { max_tokens: 64000 }), "stylist"],
    ["no schema", request([text], { output_config: { effort: "low" } }), "stylist"],
    ["a photo for the stylist", request([photo, text]), "stylist"],
    ["two photos to tag", request([photo, photo, text]), "tag"],
    ["a PNG", request([{ ...photo, source: { ...photo.source, media_type: "image/png" } }]), "tag"],
    ["two turns", { ...request([text]), messages: [{ role: "user", content: [text] }, { role: "assistant", content: [text] }] }, "stylist"],
  ] as const)("rejects %s", (_, body, feature) => {
    expect(validateRequest(body, feature, models).ok).toBe(false);
  });
});

describe("tagging's output", () => {
  it("takes whatever schema the app asks for, so a new field like the turn upright needs no proxy change", () => {
    const schema = {
      type: "object",
      properties: { name: { type: "string" }, turn: { type: "integer", enum: [0, 90, 180, 270] } },
      required: ["name", "turn"],
      additionalProperties: false,
    };
    const body = request([photo, text], { output_config: { effort: "low", format: { type: "json_schema", schema } } });
    expect(validateRequest(body, "tag", models).ok).toBe(true);
  });
});

describe("chat validation", () => {
  const user = (...content: unknown[]) => ({ role: "user", content });
  const stylist = (...content: unknown[]) => ({ role: "assistant", content });
  const said = { type: "text", text: "Try the navy chinos." };
  const exchange = [user(text), stylist(said)];
  function chat(messages: unknown[], extra: Record<string, unknown> = {}): Record<string, unknown> {
    return request([], {
      max_tokens: 2000,
      system: "You are a stylist. Closet: 1: navy chinos",
      messages,
      output_config: { effort: "medium", format: { type: "json_schema", schema: { type: "object" } } },
      ...extra,
    });
  }
  const tenExchanges = Array.from({ length: 10 }, () => exchange).flat();

  const fullPhoto = { ...photo, source: { ...photo.source, data: "/9j/" + "A".repeat(1_000_000 - 4) } };
  it.each([
    ["one message", chat([user(text)])],
    ["earlier exchanges", chat([...exchange, ...exchange, user(text)])],
    ["ten earlier exchanges", chat([...tenExchanges, user(text)])],
    ["a photo in the last message", chat([...exchange, user(text, photo)])],
    ["four photos in the last message", chat([...exchange, user(text, photo, photo, photo, photo)])],
    ["four photos at the size limit", chat([user(text, fullPhoto, fullPhoto, fullPhoto, fullPhoto)])],
    [
      "four photos, each after its number",
      chat([user(text, ...[1, 2, 3, 4].flatMap((n) => [{ type: "text", text: `Photo ${n}:` }, photo]))]),
    ],
    ["low effort", chat([user(text)], { output_config: { effort: "low", format: { type: "json_schema", schema: {} } } })],
  ] as const)("accepts %s", (_, body) => {
    expect(validateRequest(body, "chat", models)).toEqual({ ok: true, body });
  });

  const bigPhoto = { ...photo, source: { ...photo.source, data: "/9j/" + "A".repeat(1_000_001 - 4) } };
  const notJPEG = { ...photo, source: { ...photo.source, data: "iVBORw0KGgo=" } };
  it.each([
    ["an even number of messages", chat(exchange)],
    ["two user messages in a row", chat([user(text), user(text), user(text)])],
    ["starting with the assistant", chat([stylist(said), user(text), user(text)])],
    ["ending with the assistant", chat([user(text), stylist(said), stylist(said)])],
    ["no messages", chat([])],
    ["a photo in the assistant's turn", chat([user(text), stylist(said, photo), user(text)])],
    ["a photo in an earlier message", chat([user(text, photo), stylist(said), user(text)])],
    ["a photo in an earlier message, with four in the last", chat([user(text, photo), stylist(said), user(text, photo, photo, photo, photo)])],
    ["five photos", chat([user(text, photo, photo, photo, photo, photo)])],
    ["an oversized photo", chat([user(text, bigPhoto)])],
    ["an oversized fourth photo", chat([user(text, photo, photo, photo, bigPhoto)])],
    ["a fourth photo that isn't a JPEG", chat([user(text, photo, photo, photo, notJPEG)])],
    ["more than 21 messages", chat([...tenExchanges, ...exchange, user(text)])],
    ["max_tokens 4,001", chat([user(text)], { max_tokens: 4001 })],
    ["high effort", chat([user(text)], { output_config: { effort: "high", format: { type: "json_schema", schema: {} } } })],
    ["too much text", chat([...exchange, user({ type: "text", text: "a".repeat(40_000) })])],
    ["a system prompt over the cap", chat([user(text)], { system: "a".repeat(40_001) })],
    ["no schema", chat([user(text)], { output_config: { effort: "low" } })],
    ["an empty user message", chat([user()])],
    ["an empty assistant turn", chat([user(text), stylist(), user(text)])],
    ["an empty text block", chat([user({ type: "text", text: "" })])],
    ["a blank text block", chat([user(text, { type: "text", text: " \n\t" })])],
    ["a blank assistant text", chat([user(text), stylist({ type: "text", text: "  " }), user(text)])],
    ["an extra field on a message", chat([{ ...user(text), name: "me" }])],
    ["cache_control on a text block", chat([user({ ...text, cache_control: { type: "ephemeral" } })])],
    ["an extra field on an image block", chat([user(text, { ...photo, cache_control: { type: "ephemeral" } })])],
    ["an extra field on an image source", chat([user(text, { ...photo, source: { ...photo.source, url: "x" } })])],
    ["image data that isn't base64", chat([user(text, { ...photo, source: { ...photo.source, data: "/9j/4A-A_Q" } })])],
    ["too much base64 padding", chat([user(text, { ...photo, source: { ...photo.source, data: "/9j/4AAQ===" } })])],
    ["image data that isn't a JPEG", chat([user(text, { ...photo, source: { ...photo.source, data: "iVBORw0KGgo=" } })])],
  ] as const)("rejects %s", (_, body) => {
    expect(validateRequest(body, "chat", models).ok).toBe(false);
  });

  it("leaves the other features' content checks as they were", () => {
    const withCacheControl = request([photo, { ...text, cache_control: { type: "ephemeral" } }]);
    expect(validateRequest(withCacheControl, "tag", models).ok).toBe(true);
    expect(validateRequest(request([{ type: "text", text: "" }]), "stylist", models).ok).toBe(true);
  });

  it("leaves the other features at one message", () => {
    for (const feature of ["tag", "stylist", "bag"] as const) {
      expect(validateRequest(chat([user(text), stylist(said)]), feature, models).ok).toBe(false);
      expect(validateRequest(chat([...exchange, user(text)]), feature, models).ok).toBe(false);
      expect(validateRequest(chat([user(text)]), feature, models).ok).toBe(true);
    }
  });
});

describe("challenges", () => {
  it("are good for five minutes, and only ours", async () => {
    const now = Date.UTC(2026, 10, 14, 12);
    const challenge = await makeChallenge("secret", now);
    expect(await checkChallenge("secret", challenge, now + 60_000)).not.toBeNull();
    expect(await checkChallenge("secret", challenge, now + 6 * 60_000)).toBeNull();
    expect(await checkChallenge("another secret", challenge, now)).toBeNull();
    expect(await checkChallenge("secret", "not base64!", now)).toBeNull();
  });
});

describe("allowance", () => {
  const allowance = { tag: 2, stylist: 1, bag: 1 };
  const november = new Date("2026-11-14T10:00:00Z");

  it("counts uses per feature up to the allowance", () => {
    let record = newDevice(november);
    const first = takeUse(record, "tag", allowance, november);
    expect(first?.remaining).toBe(1);
    record = first!.record;
    record = takeUse(record, "tag", allowance, november)!.record;
    expect(takeUse(record, "tag", allowance, november)).toBeNull();
    expect(takeUse(record, "stylist", allowance, november)?.remaining).toBe(0);
  });

  it("starts over each month", () => {
    const record = takeUse(takeUse(newDevice(november), "tag", allowance, november)!.record, "tag", allowance, november)!.record;
    expect(takeUse(record, "tag", allowance, new Date("2026-12-01T00:00:00Z"))?.remaining).toBe(1);
  });

  it("gives a use back when Claude failed", () => {
    const record = takeUse(newDevice(november), "tag", allowance, november)!.record;
    expect(returnUse(record, "tag").used.tag).toBe(0);
  });

  it("gives a feature missing from the settings no uses", () => {
    const record = newDevice(november);
    expect(takeUse(record, "chat", allowance, november)).toBeNull();
    const withChat = takeUse(record, "chat", { ...allowance, chat: 3 }, november);
    expect(withChat?.remaining).toBe(2);
  });

  it.each([1.5, -1, Number.NaN, "3"])("treats an allowance of %s as no uses", (value) => {
    expect(takeUse(newDevice(november), "chat", { chat: value as number }, november)).toBeNull();
  });

  it("caps tokens across everyone per day", () => {
    const today = addTokens(undefined, 900, november);
    expect(underDailyCap(today, 1000, november)).toBe(true);
    expect(underDailyCap(addTokens(today, 200, november), 1000, november)).toBe(false);
    expect(underDailyCap(addTokens(today, 200, november), 1000, new Date("2026-11-15T00:00:01Z"))).toBe(true);
  });
});

describe("assertion counters", () => {
  const fresh = newDevice(new Date("2026-11-14T10:00:00Z"));
  const accept = (counters: number[]) =>
    counters.reduce<typeof fresh | null>((record, counter) => (record ? acceptCounter(record, counter) : null), fresh);

  it("accept each counter once, in any order within the window", () => {
    expect(accept([1, 3, 2, 5, 4])?.counter).toBe(5);
    expect(accept([1, 3, 2, 2])).toBeNull();
    expect(accept([1, 3, 3])).toBeNull();
    expect(accept([0])).toBeNull();
  });

  it("refuse counters that fell out of the window, and forget them", () => {
    const newest = 10 + COUNTER_WINDOW;
    expect(accept([newest, 10])).toBeNull();
    expect(accept([newest, 11])?.counter).toBe(newest);
    expect(accept([5, newest])?.recent).toEqual([]);
  });
});
