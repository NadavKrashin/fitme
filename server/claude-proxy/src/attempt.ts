// Studio attempts: one try of the app's at one studio photo, named by a UUID the app makes. The proxy remembers each
// attempt by a small marker in the device's ledger, so a drawing the phone never received can be asked for again
// without paying for it twice; the drawing itself waits in a short-lived hold (Workers KV), never in the ledger.
import type { DeviceRecord } from "./ledger";
import type { StudioRequest } from "./studio";

/** Where an attempt stands. Markers hold nothing of the request but its digest, and "done" not even that. */
export interface AttemptMarker {
  state: "drawing" | "held" | "done";
  /** When the drawing was started, in milliseconds. */
  at: number;
  /** SHA-256 of the drawing's inputs: the same attempt must ask for the same drawing. Dropped once "done". */
  digest?: string;
  /** Which request made the marker: a late refund or write from another request's claim does nothing. */
  claim?: string;
  /** When the drawing was put in the hold, in milliseconds: a miss soon after isn't taken as expiry. */
  heldAt?: number;
}

/** Markers are kept this long, then removed by the ledger's alarm. */
export const markerLifetimeMs = 7 * 24 * 60 * 60 * 1000;
/**
 * How long the proxy waits for the phone's receipt after the reply. Cloudflare allows 30 s of work after the reply
 * (`waitUntil`); 10 of them are kept for storing the drawing and marking it held, or the marker would stay "drawing"
 * and turn "gone", and the app would pay for a new one.
 */
export const receiptWaitMs = 20_000;
/** The app waits 90 s for a studio photo; the proxy's work for one ends within 85 (see handler.ts). */
export const studioDeadlineMs = 85_000;
/**
 * How long an attempt may stay "drawing" and still be in progress: a drawing can take the whole deadline and then
 * wait for the receipt before it's held, so a second ask in that time must hear "in progress", not "gone" (and pay
 * for a new one). Older, the request that made it is taken to be gone: its drawing may have been paid for, so it's
 * never drawn again for the same attempt.
 */
export const drawingLimitMs = studioDeadlineMs + receiptWaitMs + 20_000;
/**
 * A held drawing missing from the hold this soon after it was stored may only not have reached the Cloudflare
 * location asked yet: Workers KV says a change can take up to 60 s to be seen elsewhere.
 */
export const heldMissWindowMs = 2 * 60 * 1000;
/** A reply larger than this is not held. */
export const maxHeldBytes = 8_000_000;

/** The ledger's markers, by attempt. `write` is atomic: the device's record and a marker change together or not at all. */
export interface AttemptStore {
  marker(attempt: string): Promise<AttemptMarker | undefined>;
  /** A null marker removes it. */
  write(change: { record?: DeviceRecord; attempt: string; marker: AttemptMarker | null }): Promise<void>;
  markers(): Promise<Array<[string, AttemptMarker]>>;
  remove(attempts: string[]): Promise<void>;
  /** Sets the alarm for `at`, unless one is already set for earlier. */
  armAlarm(at: number): Promise<void>;
}

/** The hold: drawings the phone didn't confirm, each deleted by itself after its time-to-live. */
export interface StudioHold {
  put(key: string, value: string, ttlSeconds: number): Promise<void>;
  get(key: string): Promise<string | null>;
  delete(key: string): Promise<void>;
}

/**
 * Requests waiting for the phone's receipt of their attempt, in the device object's memory. A waiter resolves to true
 * on the receipt, or to false when its time is up. The sleep is injected so tests decide when time is up.
 */
export class ReceiptWaiters {
  private readonly waiting = new Map<string, Set<(received: boolean) => void>>();

  constructor(private readonly sleep: (ms: number) => Promise<void> = (ms) => new Promise((done) => setTimeout(done, ms))) {}

  wait(attempt: string, ms: number): { received: Promise<boolean>; stop(received: boolean): void } {
    let settle: (received: boolean) => void = () => {};
    const received = new Promise<boolean>((resolve) => (settle = resolve));
    const waiters = this.waiting.get(attempt) ?? new Set();
    waiters.add(settle);
    this.waiting.set(attempt, waiters);
    const stop = (wasReceived: boolean) => {
      waiters.delete(settle);
      if (waiters.size === 0 && this.waiting.get(attempt) === waiters) this.waiting.delete(attempt);
      settle(wasReceived);
    };
    void this.sleep(ms).then(() => stop(false));
    return { received, stop };
  }

  receive(attempt: string): void {
    const waiters = this.waiting.get(attempt);
    this.waiting.delete(attempt);
    for (const settle of waiters ?? []) settle(true);
  }
}

/** The SHA-256 of everything that decides the drawing, as hex: the same attempt with other inputs is refused. */
export async function studioDigest(request: StudioRequest, check: boolean): Promise<string> {
  const { image, background, category, name, neckline } = request;
  return sha256(JSON.stringify([image, background, category ?? null, name ?? null, neckline ?? null, check]));
}

/** The hold's key for an attempt: a hash, so it reveals neither the device nor the attempt. */
export async function holdKey(device: string, attempt: string): Promise<string> {
  return sha256(`${device}\n${attempt}`);
}

/** The app's attempt: a UUID. */
export function isAttempt(value: unknown): value is string {
  return typeof value === "string" && /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$/.test(value);
}

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}
