'use strict';
// Makes the ad's stand-in music in code: an original 120 BPM groove (soft kick, a clap on 2 and 4, an
// eighth-note shaker, a warm plucked chord loop), a paper "thwip" wherever a piece or card lands, a hit on
// the end card and a clean tail. Writes out/track.wav (15 s) and out/track-6s.wav (6 s), 48 kHz stereo.
// Plain Node, no packages; every bit of noise comes from a seeded generator, so each run gives the same file.
const fs = require('fs');
const path = require('path');

const SR = 48000;
const BPM = 120;
const BEAT = 60 / BPM; // 0.5 s, which is 15 video frames
const FPS = 30;

function mulberry32(seed) {
  return function () {
    seed |= 0; seed = (seed + 0x6D2B79F5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

class Mix {
  constructor(seconds) {
    this.n = Math.round(seconds * SR);
    this.L = new Float32Array(this.n);
    this.R = new Float32Array(this.n);
  }
  // Add a mono voice at time t (seconds), with gain and pan (-1 left to 1 right).
  add(t, samples, gain, pan = 0) {
    const start = Math.round(t * SR);
    const gl = gain * Math.cos((pan + 1) * Math.PI / 4) * Math.SQRT2;
    const gr = gain * Math.sin((pan + 1) * Math.PI / 4) * Math.SQRT2;
    for (let i = 0; i < samples.length; i++) {
      const j = start + i;
      if (j < 0 || j >= this.n) continue;
      this.L[j] += samples[i] * gl;
      this.R[j] += samples[i] * gr;
    }
  }
}

// A two-pole band-pass (RBJ cookbook), run over a buffer; centre may change per sample.
function bandpass(input, centreAt, q) {
  const out = new Float32Array(input.length);
  let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  for (let i = 0; i < input.length; i++) {
    const w0 = 2 * Math.PI * centreAt(i / SR) / SR;
    const alpha = Math.sin(w0) / (2 * q);
    const a0 = 1 + alpha;
    const b0 = alpha / a0, b2 = -alpha / a0, a1 = -2 * Math.cos(w0) / a0, a2 = (1 - alpha) / a0;
    const x = input[i];
    const y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1; x1 = x; y2 = y1; y1 = y;
    out[i] = y;
  }
  return out;
}
function onePoleLow(input, cutoff) {
  const a = Math.exp(-2 * Math.PI * cutoff / SR);
  const out = new Float32Array(input.length);
  let y = 0;
  for (let i = 0; i < input.length; i++) { y = (1 - a) * input[i] + a * y; out[i] = y; }
  return out;
}
function onePoleHigh(input, cutoff) {
  const low = onePoleLow(input, cutoff);
  return input.map((x, i) => x - low[i]);
}
function noise(seconds, rnd) {
  const out = new Float32Array(Math.round(seconds * SR));
  for (let i = 0; i < out.length; i++) out[i] = rnd() * 2 - 1;
  return out;
}

// Every voice ends in a short release, so none stops on a non-zero sample (which clicks).
function release(buf, ms = 5) {
  const n = Math.min(buf.length, Math.round(ms / 1000 * SR));
  for (let i = 0; i < n; i++) buf[buf.length - 1 - i] *= i / n;
  return buf;
}

// A two-pole high-pass (RBJ cookbook), for the master: takes out rumble under 20 Hz.
function highpass(input, cutoff, q = 0.707) {
  const w0 = 2 * Math.PI * cutoff / SR;
  const alpha = Math.sin(w0) / (2 * q);
  const c = Math.cos(w0);
  const a0 = 1 + alpha;
  const b0 = (1 + c) / 2 / a0, b1 = -(1 + c) / a0, b2 = (1 + c) / 2 / a0, a1 = -2 * c / a0, a2 = (1 - alpha) / a0;
  const out = new Float32Array(input.length);
  let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  for (let i = 0; i < input.length; i++) {
    const x = input[i];
    const y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1; x1 = x; y2 = y1; y1 = y;
    out[i] = y;
  }
  return out;
}

// ---- Instruments ----
function kick(strength = 1) {
  const len = Math.round(0.42 * SR);
  const out = new Float32Array(len);
  let phase = 0;
  for (let i = 0; i < len; i++) {
    const t = i / SR;
    const f = 46 + 74 * Math.exp(-t * 28) * strength;
    phase += 2 * Math.PI * f / SR;
    const env = Math.exp(-t * (strength > 1 ? 5 : 8.5)) * Math.min(1, t / 0.002);
    out[i] = Math.sin(phase) * env;
  }
  return release(out);
}

function clap(rnd) {
  const n = noise(0.22, rnd);
  for (let i = 0; i < n.length; i++) {
    const t = i / SR;
    // Three quick bursts then a short tail: a hand clap rather than a single tick.
    let env = 0;
    // Each burst opens over a millisecond rather than jumping in.
    for (const o of [0, 0.009, 0.019]) if (t >= o) env = Math.max(env, Math.min(1, (t - o) / 0.001) * Math.exp(-(t - o) * 160));
    // The tail opens with the third burst over 4 ms instead of jumping in, so the envelope is continuous.
    if (t >= 0.019) env = Math.max(env, 0.35 * Math.min(1, (t - 0.019) / 0.004) * Math.exp(-(t - 0.019) * 22));
    n[i] *= env;
  }
  return release(bandpass(n, () => 1350, 1.1));
}

function shaker(rnd) {
  const n = onePoleHigh(noise(0.09, rnd), 5500);
  for (let i = 0; i < n.length; i++) {
    const t = i / SR;
    n[i] *= Math.min(1, t / 0.012) * Math.exp(-t * 48);
  }
  return release(n);
}

// Karplus-Strong plucked string, softened, for a warm chord.
function pluck(freq, seconds, rnd, damping = 0.9965) {
  const len = Math.round(seconds * SR);
  const period = Math.max(2, Math.round(SR / freq));
  const buf = onePoleLow(noise(period / SR, rnd), 2200);
  const out = new Float32Array(len);
  let idx = 0;
  for (let i = 0; i < len; i++) {
    const a = buf[idx], b = buf[(idx + 1) % period];
    const v = damping * 0.5 * (a + b);
    out[i] = a;
    buf[idx] = v;
    idx = (idx + 1) % period;
  }
  // A short fade-in takes the click off the attack; a soft low-pass makes it warm rather than twangy.
  for (let i = 0; i < 96 && i < len; i++) out[i] *= i / 96;
  return release(onePoleLow(out, 3200));
}

function sine(freq, seconds, decay) {
  const len = Math.round(seconds * SR);
  const out = new Float32Array(len);
  for (let i = 0; i < len; i++) {
    const t = i / SR;
    out[i] = Math.sin(2 * Math.PI * freq * t) * Math.exp(-t * decay) * Math.min(1, t / 0.01);
  }
  return release(out);
}

// Paper "thwip": a short noise sweep upward, with a little crinkle.
function thwip(rnd, soft = false) {
  const dur = soft ? 0.07 : 0.1;
  const n = noise(dur, rnd);
  const crinkle = mulberry32(Math.floor(rnd() * 1e9));
  for (let i = 0; i < n.length; i++) {
    const t = i / SR;
    n[i] *= Math.min(1, t / 0.004) * Math.exp(-t * (soft ? 60 : 38)) * (0.65 + 0.35 * crinkle());
  }
  return release(bandpass(n, t => 700 + (soft ? 2600 : 3600) * Math.min(1, t / dur), 2.2));
}

// A swish for the print being whisked away: a falling sweep.
function swish(rnd) {
  const dur = 0.24;
  const n = noise(dur, rnd);
  for (let i = 0; i < n.length; i++) {
    const t = i / SR;
    n[i] *= Math.sin(Math.PI * t / dur) ** 2;
  }
  return release(bandpass(n, t => 4200 - 3000 * (t / dur), 1.4));
}

// A soft paper slide for each wipe: lower and gentler than the swish.
function paperSlide(rnd) {
  const dur = 0.2;
  const n = noise(dur, rnd);
  const grain = mulberry32(Math.floor(rnd() * 1e9));
  for (let i = 0; i < n.length; i++) {
    const t = i / SR;
    n[i] *= Math.sin(Math.PI * t / dur) ** 1.5 * (0.75 + 0.25 * grain());
  }
  return release(bandpass(n, t => 1400 + 1600 * (t / dur), 0.9));
}

const NOTE = name => {
  const m = /^([A-G])(#|b)?(\d)$/.exec(name);
  const base = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 }[m[1]] + (m[2] === '#' ? 1 : m[2] === 'b' ? -1 : 0);
  return 440 * Math.pow(2, (base + 12 * (Number(m[3]) + 1) - 69) / 12);
};
// Four bars of two seconds each: Fmaj7, Em7, Dm7, Cmaj7 (a gentle descending loop).
const CHORDS = [
  { root: 'F2', notes: ['F3', 'A3', 'C4', 'E4'] },
  { root: 'E2', notes: ['E3', 'G3', 'B3', 'D4'] },
  { root: 'D2', notes: ['D3', 'F3', 'A3', 'C4'] },
  { root: 'C2', notes: ['C3', 'E3', 'G3', 'B3'] },
];

function strum(mix, t, chord, rnd, gain, seconds = 1.1, damping = 0.9965) {
  chord.notes.forEach((n, i) => {
    mix.add(t + i * 0.012, pluck(NOTE(n), seconds, rnd, damping), gain, -0.45 + 0.3 * i);
  });
}

function build(opts) {
  const rnd = mulberry32(opts.seed);
  const mix = new Mix(opts.seconds);
  const hit = opts.hitFrame / FPS;
  const bars = Math.ceil(opts.seconds / (4 * BEAT));
  for (let bar = 0; bar < bars; bar++) {
    const t0 = bar * 4 * BEAT;
    const chord = CHORDS[bar % CHORDS.length];
    for (let b = 0; b < 4; b++) {
      const t = t0 + b * BEAT;
      if (t >= opts.grooveEnd) continue;
      // A hit on a beat takes the place of that beat's kick and clap rather than stacking on them.
      const onHit = Math.abs(t - hit) < 0.02;
      if (!onHit) mix.add(t, kick(), 0.62);
      if ((b === 1 || b === 3) && !onHit) mix.add(t, clap(rnd), 0.85, 0.08);
      for (const half of [0, 0.5]) {
        const ts = t + half * BEAT;
        if (ts < opts.grooveEnd) mix.add(ts, shaker(rnd), half ? 0.12 : 0.07, 0.35);
      }
    }
    // The pluck pattern: on 1, on the "and" of 2, and on 4.
    for (const off of [0, 1.5 * BEAT, 3 * BEAT]) {
      const t = t0 + off;
      if (t < opts.grooveEnd) strum(mix, t, chord, rnd, off === 0 ? 0.16 : 0.12);
    }
    if (t0 < opts.grooveEnd) {
      mix.add(t0, sine(NOTE(chord.root), 1.6, 2.2), 0.20);
      mix.add(t0 + 1.5 * BEAT, sine(NOTE(chord.root), 0.9, 3.2), 0.12);
    }
  }

  for (const f of opts.thwips) mix.add(f / FPS, thwip(rnd), 2.2, (rnd() - 0.5) * 0.5);
  for (const f of opts.softThwips || []) mix.add(f / FPS, thwip(rnd, true), 1.3, (rnd() - 0.5) * 0.4);
  for (const f of opts.swishes || []) mix.add(f / FPS, swish(rnd), 0.30, 0.3);
  for (const f of opts.wipes || []) mix.add(f / FPS, paperSlide(rnd), 0.45, -0.2);

  // The end-card hit: a deep thump, a low sine and a full strum together.
  // It uses the chord of the bar it falls in, so it never clashes with the loop.
  const hitChord = CHORDS[Math.floor(hit / (4 * BEAT)) % CHORDS.length];
  mix.add(hit, kick(1.4), 0.85);
  mix.add(hit, sine(NOTE(hitChord.root) / 2, 1.4, 2.6), 0.32);
  strum(mix, hit, hitChord, rnd, 0.17, 1.6);

  // The tail: a last chord that rings and fades to silence before the end.
  const tail = opts.grooveEnd;
  strum(mix, tail, { notes: ['C3', 'G3', 'E4', 'B4'] }, rnd, 0.17, opts.seconds - tail, 0.9985);
  mix.add(tail, sine(NOTE('C2'), opts.seconds - tail, 3), 0.22);

  // Master: a 20 Hz high-pass, a gentle soft-clip, a fade that reaches silence 60 ms before the end, then
  // normalise to -1 dBFS.
  mix.L = highpass(mix.L, 20);
  mix.R = highpass(mix.R, 20);
  const fadeEnd = opts.seconds - 0.06;
  const fadeStart = fadeEnd - 0.5;
  let peak = 0;
  for (let i = 0; i < mix.n; i++) {
    const t = i / SR;
    const g = t < fadeStart ? 1 : t >= fadeEnd ? 0 : Math.cos((t - fadeStart) / (fadeEnd - fadeStart) * Math.PI / 2) ** 2;
    mix.L[i] = Math.tanh(mix.L[i] * 1.1) * g;
    mix.R[i] = Math.tanh(mix.R[i] * 1.1) * g;
    peak = Math.max(peak, Math.abs(mix.L[i]), Math.abs(mix.R[i]));
  }
  const norm = peak > 0 ? 0.891 / peak : 1;
  return { L: mix.L.map(x => x * norm), R: mix.R.map(x => x * norm) };
}

function writeWav(file, { L, R }) {
  const n = L.length;
  const data = Buffer.alloc(n * 4);
  for (let i = 0; i < n; i++) {
    data.writeInt16LE(Math.round(Math.max(-1, Math.min(1, L[i])) * 32767), i * 4);
    data.writeInt16LE(Math.round(Math.max(-1, Math.min(1, R[i])) * 32767), i * 4 + 2);
  }
  const h = Buffer.alloc(44);
  h.write('RIFF', 0); h.writeUInt32LE(36 + data.length, 4); h.write('WAVE', 8);
  h.write('fmt ', 12); h.writeUInt32LE(16, 16); h.writeUInt16LE(1, 20); h.writeUInt16LE(2, 22);
  h.writeUInt32LE(SR, 24); h.writeUInt32LE(SR * 4, 28); h.writeUInt16LE(4, 32); h.writeUInt16LE(16, 34);
  h.write('data', 36); h.writeUInt32LE(data.length, 40);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, Buffer.concat([h, data]));
}

// Cue frames, from index.html. A landing's sound goes on its impact frame (the squash pose).
const INTO_PHONE = [15, 23, 30, 38];   // the four loose pieces going into the phone
const SCREEN_CHANGE = 45;              // the phone's screen turns to the outfit
const out = path.join(__dirname, 'out');

writeWav(path.join(out, 'track.wav'), build({
  seed: 15,
  seconds: 15,
  grooveEnd: 14.0,
  // Pieces into the phone; the outfit on screen at 45; the print at 105; the cut-out at 135; the cut-out
  // landing on its tile at 150; beat 3's screen arriving on the outfit at 270; the end card's four pieces
  // at 367-390.
  thwips: [...INTO_PHONE, SCREEN_CHANGE, 105, 135, 150, 270, 367, 375, 382, 390],
  // The loop on the weather row at 225; beat 3's screen starting to scroll at 264; the end card's words.
  softThwips: [225, 264, 352, 359, 366],
  // The cut-out picked up and sent into the phone.
  swishes: [144],
  wipes: [90, 195, 330],
  // The end-card hit goes with the logo's impact, on the beat after the wipe has cleared.
  hitFrame: 345,
}));

// The 6 s cut: beat 1 to frame 74, then the end card from frame 75 (master frame 330), so the end card's
// cues come 255 frames earlier.
const END = f => f - 255;
writeWav(path.join(out, 'track-6s.wav'), build({
  seed: 6,
  seconds: 6,
  grooveEnd: 5.0,
  thwips: [...INTO_PHONE, SCREEN_CHANGE, END(367), END(375), END(382), END(390)],
  softThwips: [END(352), END(359), END(366)],
  wipes: [75],
  hitFrame: END(345),
}));

console.log('Wrote out/track.wav (15 s) and out/track-6s.wav (6 s).');
