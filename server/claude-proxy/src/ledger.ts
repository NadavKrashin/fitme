// What each device has used this month, and what all devices have used today. Plain data and functions, so the
// Durable Objects that hold them stay thin and the rules are testable.
import type { AttestedKey } from "./attest";
import type { Feature } from "./validate";

/** Monthly uses per feature, as set in `wrangler.toml`. A feature missing from it has none (see `usesAllowed`). */
export type Allowance = Partial<Record<Feature, number>>;

export interface DeviceRecord {
  key?: AttestedKey;
  /** The highest counter accepted so far (0 after attestation). */
  counter: number;
  /** Counters below `counter`, within the window, already accepted: each request is served once. */
  recent?: number[];
  /** "2026-11": uses reset when the month changes (UTC). */
  month: string;
  used: Partial<Record<Feature, number>>;
  /** The last UTC day the device used the AI, for the daily totals' count of phones. Absent until it first does. */
  seenDay?: string;
}

export function newDevice(now: Date): DeviceRecord {
  return { counter: 0, month: monthOf(now), used: {} };
}

/**
 * How far behind the newest accepted counter a request may still arrive. The device numbers its signatures in
 * order, but requests sent together (photos tagged a few at a time) reach the proxy in any order.
 */
export const COUNTER_WINDOW = 64;

/** Accepts an assertion's counter once, returning the updated record, or null for a replay or a stale counter. */
export function acceptCounter(record: DeviceRecord, counter: number): DeviceRecord | null {
  const recent = record.recent ?? [];
  if (counter > record.counter) {
    const floor = counter - COUNTER_WINDOW;
    return { ...record, counter, recent: [...recent, record.counter].filter((seen) => seen > floor && seen > 0) };
  }
  const stale = counter <= 0 || counter <= record.counter - COUNTER_WINDOW;
  if (stale || counter === record.counter || recent.includes(counter)) return null;
  return { ...record, recent: [...recent, counter] };
}

export function monthOf(date: Date): string {
  return date.toISOString().slice(0, 7);
}

export function dayOf(date: Date): string {
  return date.toISOString().slice(0, 10);
}

/** Takes one use of `feature` if the allowance has room, and says how many are left. */
export function takeUse(
  record: DeviceRecord,
  feature: Feature,
  allowance: Allowance,
  now: Date,
): { record: DeviceRecord; remaining: number } | null {
  const current = record.month === monthOf(now) ? record : { ...record, month: monthOf(now), used: {} };
  const used = current.used[feature] ?? 0;
  const allowed = usesAllowed(allowance, feature);
  if (used >= allowed) return null;
  return {
    record: { ...current, used: { ...current.used, [feature]: used + 1 } },
    remaining: allowed - used - 1,
  };
}

/**
 * A feature's monthly uses. The allowance is parsed from settings JSON, so a value can be missing (a feature added
 * to the app before the settings) or not a count at all: either gives 0 uses, never unlimited.
 */
function usesAllowed(allowance: Allowance, feature: Feature): number {
  const value: unknown = allowance[feature];
  return Number.isInteger(value) && (value as number) >= 0 ? (value as number) : 0;
}

/** Gives a use back when Claude failed, so a server error doesn't cost the user. */
export function returnUse(record: DeviceRecord, feature: Feature): DeviceRecord {
  const used = record.used[feature] ?? 0;
  return used > 0 ? { ...record, used: { ...record.used, [feature]: used - 1 } } : record;
}

export interface DailyRecord {
  day: string;
  tokens: number;
}

/** Whether today's spend across every device is still under the cap. */
export function underDailyCap(record: DailyRecord | undefined, cap: number, now: Date): boolean {
  return !record || record.day !== dayOf(now) || record.tokens < cap;
}

export function addTokens(record: DailyRecord | undefined, tokens: number, now: Date): DailyRecord {
  const today = dayOf(now);
  return { day: today, tokens: (record?.day === today ? record.tokens : 0) + tokens };
}

/** Studio photos drawn today across every device: each costs the same, so they're counted, not weighed in tokens. */
export interface DailyImages {
  day: string;
  images: number;
}

/** Takes one of today's studio photos if the budget has room, or returns null. */
export function takeDailyImage(record: DailyImages | undefined, cap: number, now: Date): DailyImages | null {
  const today = dayOf(now);
  const used = record?.day === today ? record.images : 0;
  return used < cap ? { day: today, images: used + 1 } : null;
}

/**
 * Gives one back to the day it was taken from (`day`, from `takeDailyImage`) when the photo wasn't drawn. Google can
 * answer after midnight; that day's count is someone else's.
 */
export function returnDailyImage(record: DailyImages | undefined, day: string): DailyImages | undefined {
  if (!record || record.day !== day || record.images === 0) return record;
  return { ...record, images: record.images - 1 };
}
