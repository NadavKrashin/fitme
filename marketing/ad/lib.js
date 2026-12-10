'use strict';
// Shared by render.js and check.js: open the ad page in the Chrome already installed on this Mac.
const path = require('path');
const fs = require('fs');

const CHROME = process.env.CHROME_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
// 1 renders 1080x1920; 4/3 renders the same layout at 1440x2560.
const SCALE = Number(process.env.SCALE || 1);
const OUT = path.join(__dirname, 'out');

async function openAd() {
  // puppeteer-core is an ES module; importing it avoids Node's require() warning.
  const puppeteer = (await import('puppeteer-core')).default;
  if (!fs.existsSync(CHROME)) throw new Error(`Chrome not found at ${CHROME}; set CHROME_PATH.`);
  const browser = await puppeteer.launch({
    executablePath: CHROME,
    headless: true,
    args: ['--allow-file-access-from-files', '--force-color-profile=srgb', '--hide-scrollbars',
      '--font-render-hinting=none', '--disable-lcd-text'],
  });
  const page = await browser.newPage();
  await page.setViewport({ width: 1080, height: 1920, deviceScaleFactor: SCALE });
  const errors = [];
  page.on('pageerror', e => errors.push(String(e)));
  page.on('requestfailed', r => errors.push(`Failed to load ${r.url()}`));
  await page.goto('file://' + path.join(__dirname, 'index.html'), { waitUntil: 'load' });
  await page.evaluate(() => window.adReady);
  if (errors.length) throw new Error(errors.join('\n'));
  return { browser, page };
}

const pad = n => String(n).padStart(4, '0');

module.exports = { openAd, SCALE, OUT, pad };
