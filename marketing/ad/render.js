'use strict';
// Steps the ad's timeline in headless Chrome, saves every frame, then has ffmpeg make the three videos and
// two contact sheets. Run `npm run audio` first: the videos take their sound from out/track.wav and
// out/track-6s.wav.
const path = require('path');
const fs = require('fs');
const { execFileSync } = require('child_process');
const { openAd, SCALE, OUT, pad } = require('./lib');

const FRAMES = path.join(OUT, 'frames');
const B_OWN = 66;

function ffmpeg(args) {
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', ...args], { stdio: 'inherit' });
}

// A folder of symlinks, so a video can reuse frames rendered for another without copying them.
function linkSequence(dir, sources) {
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  sources.forEach((src, i) => fs.symlinkSync(path.relative(dir, src), path.join(dir, pad(i) + '.png')));
}

// AAC adds one 1024-sample priming frame, and with no edit list to hide it, it counts towards the
// audio's length. Cutting the track to whole frames, one short of the video's length, keeps the audio
// inside the video (the track is already silent by then), so the file lasts exactly as long as the video.
function audioSamples(frameCount) {
  return (Math.floor((frameCount / 30) * 48000 / 1024) - 1) * 1024;
}

function encode(frameDir, frameCount, audio, out) {
  if (!fs.existsSync(audio)) throw new Error(`${audio} is missing; run npm run audio first.`);
  ffmpeg([
    '-framerate', '30', '-start_number', '0', '-i', path.join(frameDir, '%04d.png'),
    '-i', audio,
    '-map', '0:v:0', '-map', '1:a:0',
    '-frames:v', String(frameCount),
    '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p',
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '16', '-profile:v', 'high', '-pix_fmt', 'yuv420p',
    // The level that fits the frame size, rather than whatever the preset lands on.
    '-level:v', SCALE > 1 ? '5.1' : '4.2',
    '-r', '30', '-fps_mode', 'cfr', '-g', '30',
    '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709',
    '-af', `atrim=end_sample=${audioSamples(frameCount)}`,
    '-c:a', 'aac', '-b:a', '192k', '-ar', '48000', '-ac', '2',
    // Meta rejects files with edit lists, so none is written (check.js proves it). Without one, the
    // muxer would normally shift the video by the B-frame delay and stretch the file past 15.000 s;
    // negative composition offsets keep the video starting at 0 instead.
    '-movflags', '+faststart+negative_cts_offsets', '-use_editlist', '0',
    out,
  ]);
}

function sheet(frameDir, numbers, cols, out) {
  const tmp = path.join(FRAMES, 'sheet-tmp');
  linkSequence(tmp, numbers.map(n => path.join(frameDir, pad(n) + '.png')));
  const rows = Math.ceil(numbers.length / cols);
  ffmpeg(['-framerate', '1', '-i', path.join(tmp, '%04d.png'),
    '-vf', `scale=270:480:flags=lanczos,tile=${cols}x${rows}:padding=8:margin=8:color=0x444444`,
    '-frames:v', '1', '-q:v', '3', out]);
  fs.rmSync(tmp, { recursive: true, force: true });
}

async function main() {
  const t0 = Date.now();
  fs.mkdirSync(OUT, { recursive: true });
  const dirA = path.join(FRAMES, 'a');
  const dirB = path.join(FRAMES, 'b');
  for (const d of [dirA, dirB]) { fs.rmSync(d, { recursive: true, force: true }); fs.mkdirSync(d, { recursive: true }); }

  const { browser, page } = await openAd();
  const { TOTAL } = await page.evaluate(() => window.TIMELINE);
  const jobs = [];
  for (let f = 0; f < TOTAL; f++) jobs.push({ variant: 'a', f, dir: dirA });
  // Opening B differs from A while its opening is on screen: frames 0-59, and under the wipe into beat 2
  // until that wipe has finished (65). From 66 on, B is A's frames.
  for (let f = 0; f < B_OWN; f++) jobs.push({ variant: 'b', f, dir: dirB });
  for (const [i, job] of jobs.entries()) {
    await page.evaluate((f, v) => window.renderFrame(f, v), job.f, job.variant);
    await page.screenshot({ path: path.join(job.dir, pad(job.f) + '.png'), type: 'png' });
    if (i % 50 === 0) process.stdout.write(`frame ${i + 1}/${jobs.length}\n`);
  }
  // The 6 s cut reuses A's frames, except during its own wipe from the opening into the end card, where
  // the paper underneath is the opening rather than the swap.
  const dirShortOwn = path.join(FRAMES, 'short-own');
  fs.rmSync(dirShortOwn, { recursive: true, force: true });
  fs.mkdirSync(dirShortOwn, { recursive: true });
  const shortSources = [];
  for (let f = 0; f < 180; f++) {
    const s = await page.evaluate((x) => window.sourceFrame('short', x), f);
    if (s.prevScene !== undefined && s.frame < 345 + 6) {
      await page.evaluate((x) => window.renderOutputFrame('short', x), f);
      const file = path.join(dirShortOwn, pad(f) + '.png');
      await page.screenshot({ path: file, type: 'png' });
      shortSources.push(file);
    } else {
      shortSources.push(path.join(s.variant === 'b' ? dirB : dirA, pad(s.frame) + '.png'));
    }
  }
  await browser.close();

  const dirBFull = path.join(FRAMES, 'b-full');
  linkSequence(dirBFull, Array.from({ length: TOTAL }, (_, f) => path.join(f < B_OWN ? dirB : dirA, pad(f) + '.png')));
  const dirShort = path.join(FRAMES, 'short');
  linkSequence(dirShort, shortSources);

  const track = path.join(OUT, 'track.wav');
  const track6 = path.join(OUT, 'track-6s.wav');
  encode(dirA, TOTAL, track, path.join(OUT, 'fitforme-ad-a.mp4'));
  encode(dirBFull, TOTAL, track, path.join(OUT, 'fitforme-ad-b.mp4'));
  encode(dirShort, 180, track6, path.join(OUT, 'fitforme-ad-6s.mp4'));

  sheet(dirA, Array.from({ length: 30 }, (_, i) => i * 15), 6, path.join(OUT, 'sheet-a.jpg'));
  sheet(dirB, Array.from({ length: 12 }, (_, i) => i * 5), 6, path.join(OUT, 'sheet-b.jpg'));
  console.log(`Rendered ${jobs.length} frames at scale ${SCALE} in ${((Date.now() - t0) / 1000).toFixed(0)} s.`);
  console.log('Wrote out/fitforme-ad-a.mp4, out/fitforme-ad-b.mp4, out/fitforme-ad-6s.mp4, out/sheet-a.jpg, out/sheet-b.jpg');
}

main().catch(e => { console.error(e.message || e); process.exit(1); });
