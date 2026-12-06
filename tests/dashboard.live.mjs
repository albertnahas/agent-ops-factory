// Opens a built dashboard.html at phone width and drives the running.js beside it, as `fleet.py --running` would: a run
// appears within one poll with no reload, a drawer's half-typed message survives the redraw, the run leaves within one
// poll once the file drops it, and a stale file gives way to what the build saw. Prints one JSON line.
// Usage: node tests/dashboard.live.mjs <dashboard.html> <loop> [video folder]   Rewrites running.js beside the page.
import {writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file, loop, video] = process.argv.slice(2), phone = {width: 390, height: 844}, errors = [];
const iso = (s) => new Date(Date.now() + s * 1000).toISOString();
const put = (rows, age = 0) => writeFileSync(join(dirname(file), 'running.js'), 'window.FLEET_RUNNING = ' + JSON.stringify({at: iso(-age), rows}) + ';\n');
const run = {[loop]: {running_since: iso(-240), running_until: iso(3600), usual_secs: 600}};
put({});
const browser = await pw.chromium.launch(), ctx = await browser.newContext({viewport: phone, ...(video && {recordVideo: {dir: video, size: phone}})});
const page = await ctx.newPage();
page.on('pageerror', (e) => errors.push(String(e)));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
await page.goto('file://' + file); await page.waitForFunction(() => dash.data('loops').status === 'ok');
const busy = () => page.evaluate(() => [...document.querySelectorAll('.fx-busy')].map((b) => b.dataset.loop).filter(Boolean));
const until = async (want) => { const t = Date.now(); await page.waitForFunction((w) => [...document.querySelectorAll('.fx-busy')].length === w, want, {timeout: 15000}).catch(() => {}); return Math.round((Date.now() - t) / 1000); };
const out = {before: await busy()};
put(run); out.inS = await until(1); out.on = await busy();
await page.locator(`.fx-busy[data-loop="${loop}"]`).first().scrollIntoViewIfNeeded(); if (video) await page.waitForTimeout(3000);
await page.locator(`.fx-busy[data-loop="${loop}"]`).first().click();
const box = page.locator('.fx-sheet textarea').first(); await box.fill('half a thought'); await box.focus();
put({}); out.outS = await until(0); out.off = await busy();
out.draft = await box.inputValue().catch(() => null); out.focused = await page.evaluate(() => document.activeElement?.tagName + ' ' + document.activeElement?.selectionStart);
await page.keyboard.press('Escape'); if (video) await page.waitForTimeout(1500);
put(run, 600); await page.waitForTimeout(11000); out.stale = await busy();
out.errors = errors;
await ctx.close(); await browser.close();
console.log(JSON.stringify(out));
