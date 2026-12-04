// Studio photos: the app sends the photo of one piece (cut out, or cropped around it) and what the piece is; the
// proxy asks Google's image model to draw it again as a shop's product photo. The prompt is fixed here, so a genuine
// install can't use the key as a general image endpoint: the app chooses only the background and names the piece.

/** Google's Nano Banana 2.1 (Gemini image model), through the Interactions API. */
export const googleEndpoint = "https://generativelanguage.googleapis.com/v1beta/interactions";
/** The response schema with `steps`, the default since May 2026; sent so a change of default can't surprise us. */
export const googleApiRevision = "2026-05-20";

/** The app picks the background by how light the piece is, so it can cut the piece out again. */
const backgrounds = { white: "pure white (#FFFFFF)", lightGray: "plain mid gray (#9A9A9A)" } as const;
export type StudioBackground = keyof typeof backgrounds;

/** The app's item categories (`ItemCategory` raw values). */
const clothing = ["outerwear", "midLayer", "top", "onePiece", "bottom"] as const;
const others = ["shoes", "bag", "hat", "scarf", "belt", "watch", "jewelry", "accessory"] as const;
type Category = (typeof clothing)[number] | (typeof others)[number];
const categoryWords: Record<Category, string> = {
  outerwear: "jacket or coat",
  midLayer: "layer worn over a top",
  top: "top",
  onePiece: "dress or jumpsuit",
  bottom: "trousers, shorts or skirt",
  shoes: "pair of shoes",
  bag: "bag",
  hat: "hat",
  scarf: "scarf",
  belt: "belt",
  watch: "watch",
  jewelry: "piece of jewelry",
  accessory: "accessory",
};

export interface StudioRequest {
  /** Base64 JPEG. */
  image: string;
  background: StudioBackground;
  category?: Category;
  /** What the owner calls it ("Cream shearling aviator jacket"), from tagging. */
  name?: string;
}

/** A name from tagging: words and light punctuation, one short line. Nothing that reads like an instruction block. */
const namePattern = /^[\p{L}\p{N} .,'&()/-]{1,60}$/u;
/** Base64 of a JPEG: its first bytes, FF D8 FF, encode as "/9j/". */
const jpegBase64 = /^\/9j\/[A-Za-z0-9+/]*={0,2}$/;
const allowedKeys = new Set(["image", "background", "category", "name"]);
/** Checked against these, not with `in` on the objects above: `in` also finds "constructor" and "toString". */
const backgroundNames: ReadonlySet<string> = new Set(Object.keys(backgrounds));
const categoryNames: ReadonlySet<string> = new Set(Object.keys(categoryWords));

export type StudioValidation = { ok: true; request: StudioRequest } | { ok: false; reason: string };

export function validateStudio(body: unknown, maxImageChars: number): StudioValidation {
  if (typeof body !== "object" || body === null || Array.isArray(body)) return fail("body must be a JSON object");
  const fields = body as Record<string, unknown>;
  const extra = Object.keys(fields).filter((key) => !allowedKeys.has(key));
  if (extra.length > 0) return fail(`unsupported fields: ${extra.sort().join(", ")}`);
  const { image, background, category, name } = fields;
  if (typeof image !== "string" || image.length > maxImageChars || !jpegBase64.test(image)) {
    return fail("image must be a base64 JPEG");
  }
  if (typeof background !== "string" || !backgroundNames.has(background)) return fail("background not allowed");
  if (category !== undefined && (typeof category !== "string" || !categoryNames.has(category))) {
    return fail("unknown category");
  }
  if (name !== undefined && (typeof name !== "string" || !namePattern.test(name))) return fail("name not allowed");
  return {
    ok: true,
    request: {
      image,
      background: background as StudioBackground,
      category: category as Category | undefined,
      name: name as string | undefined,
    },
  };
}

function fail(reason: string): StudioValidation {
  return { ok: false, reason };
}

/** The one prompt every studio photo is drawn from. */
export function studioPrompt(request: StudioRequest): string {
  const kind = request.category ? categoryWords[request.category] : "piece of clothing";
  const piece = request.name ? `the ${request.name.toLowerCase()} (a ${kind})` : `the ${kind}`;
  const isClothing = !request.category || (clothing as readonly string[]).includes(request.category);
  const pose = isClothing
    ? "Front view, laid out flat and complete, as on a shop's product page: sleeves out, collar and hem in view, " +
      "smooth, with no folds, creases or wrinkles. If it is crumpled or folded in the photo, unfold it."
    : "A clean product view, upright and whole, as on a shop's product page.";
  return [
    `Make a studio product photo of ${piece} in this photo. Ignore everything else in it: people, hands, ` +
      "bedding, floors, furniture and any other clothes.",
    pose,
    `Background: ${backgrounds[request.background]}, flat and even, filling the whole image, with no shadow, ` +
      "gradient or texture. Soft, even, neutral light.",
    "No hanger, mannequin, person, hands, labels, price tags, props or text.",
    "Keep the piece exactly as it is: the same color and shade, pattern and stripe widths, logos, prints, buttons, " +
      "zips, pockets, stitching, fabric and proportions. Don't add or remove any detail. Center it with a little " +
      "space around it.",
  ].join("\n");
}

/** The Interactions API request: the photo and the prompt in, one square JPEG at 1K out, nothing kept by Google. */
export function googleRequest(request: StudioRequest, model: string): Record<string, unknown> {
  return {
    model,
    input: [
      { type: "text", text: studioPrompt(request) },
      { type: "image", mime_type: "image/jpeg", data: request.image },
    ],
    response_format: { type: "image", mime_type: "image/jpeg", aspect_ratio: "1:1", image_size: "1K" },
    store: false,
  };
}

/** The last image the model drew, or null when the reply has none (it may answer in text instead, or decline). */
export function readGoogleReply(reply: unknown): { data: string; mimeType: string } | null {
  const steps = (reply as { steps?: unknown })?.steps;
  if (!Array.isArray(steps)) return null;
  let image: { data: string; mimeType: string } | null = null;
  for (const step of steps) {
    if (step?.type !== "model_output" || !Array.isArray(step.content)) continue;
    for (const block of step.content) {
      if (block?.type === "image" && typeof block.data === "string" && block.data.length > 0) {
        image = { data: block.data, mimeType: typeof block.mime_type === "string" ? block.mime_type : "image/jpeg" };
      }
    }
  }
  return image;
}

export interface GoogleSettings {
  apiKey: string;
  model: string;
  timeoutMs: number;
  fetch: typeof fetch;
}

/**
 * Asks Google for the studio photo: the image, or null when Google answered without one. Rejects when Google can't be
 * reached or takes longer than `timeoutMs`. Neither the photo nor Google's reply is logged (they're the user's
 * clothes); only the status, when it failed.
 */
export async function callGoogle(
  request: StudioRequest,
  settings: GoogleSettings,
): Promise<{ data: string; mimeType: string } | null> {
  const response = await settings.fetch(googleEndpoint, {
    method: "POST",
    headers: { "content-type": "application/json", "x-goog-api-key": settings.apiKey, "api-revision": googleApiRevision },
    body: JSON.stringify(googleRequest(request, settings.model)),
    signal: AbortSignal.timeout(settings.timeoutMs),
  });
  if (!response.ok) {
    console.warn(`Studio photo failed: Google answered ${response.status}`);
    await response.body?.cancel();
    return null;
  }
  const image = readGoogleReply(await response.json());
  if (!image) console.warn("Studio photo failed: Google's reply had no image");
  return image;
}
