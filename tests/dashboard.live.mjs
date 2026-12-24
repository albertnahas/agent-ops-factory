// Opens a built dashboard.html at phone width and drives the running.js beside it, as `fleet.py --running` would: a run
// appears within one poll with no reload, nothing redraws while only its trust moves on, a drawer's half-typed message
// survives the redraw, the run leaves within one poll once the file drops it, a New loop form keeps its field through a
// redraw, and a stale file gives way to what the build saw. Prints one JSON line.
// Usage: node tests/dashboard.live.mjs <dashboard.html> <loop> [video folder]   Rewrites running.js beside the page.
import {writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file, loop, video] = process.argv.slice(2), phone = {width: 390, height: 844}, errors = [];
const iso = (s) => new Date(Date.now() + s * 1000).toISOString();
const put = (rows, age = 0) => writeFileSync(join(dirname(file), 'running.js'), 'window.FLEET_RUNNING = ' + JSON.stringify({at: iso(-age), rows}) + ';\n');
const since = iso(-240), run = (until = 3600) => ({[loop]: {running_since: since, running_until: iso(until), usual_secs: 600}});
put({});
const browser = await pw.chromium.launch(), ctx = await browser.newContext({viewport: phone, ...(video && {recordVideo: {dir: video, size: phone}})});
const page = await ctx.newPage();
page.on('pageerror', (e) => errors.push(String(e)));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
await page.goto('file://' + file); await page.waitForFunction(() => dash.data('loops').status === 'ok');
await page.$$eval('.fx-phead[aria-expanded="false"]', (bs) => bs.forEach((b) => b.click()));
const busy = () => page.evaluate(() => [...document.querySelectorAll('.fx-busy')].map((b) => b.dataset.loop).filter(Boolean));
const until = async (want) => { const t = Date.now(); await page.waitForFunction((w) => [...document.querySelectorAll('.fx-busy')].length === w, want, {timeout: 15000}).catch(() => {}); return Math.round((Date.now() - t) / 1000); };
const out = {before: await busy()};
put(run()); out.inS = await until(1); out.on = await busy();
/* the same run with a later trust each poll, as --running writes one with no usual length: the row stays the same node */
await page.evaluate((l) => { document.querySelector(`.fx-busy[data-loop="${l}"]`).dataset.probe = '1'; }, loop);
put(run(3700)); await page.waitForTimeout(11000);
out.still = await page.evaluate((l) => document.querySelector(`.fx-busy[data-loop="${l}"]`)?.dataset.probe === '1', loop);
await page.locator(`.fx-busy[data-loop="${loop}"]`).first().scrollIntoViewIfNeeded(); if (video) await page.waitForTimeout(3000);
await page.locator(`.fx-busy[data-loop="${loop}"]`).first().click();
await page.click('.fx-deep > summary');
const box = page.locator('.fx-sheet textarea').first(); await box.fill('half a thought'); await box.focus();
put({}); out.outS = await until(0); out.off = await busy();
out.draft = await box.inputValue().catch(() => null); out.focused = await page.evaluate(() => document.activeElement?.tagName + ' ' + document.activeElement?.selectionStart);
await page.keyboard.press('Escape'); if (video) await page.waitForTimeout(1500);
/* the New loop form: its fields have ids, no labels of their own */
await page.click('#tab-factory'); await page.click('button:has-text("New loop")'); const field = page.locator('.fx-sheet input[id], .fx-sheet textarea[id]').first();
const id = await field.getAttribute('id'); await field.fill('ab'); await field.focus();
put(run()); await until(1);
out.form = await page.evaluate((id) => document.activeElement?.id === id, id);
await page.keyboard.press('Escape');
put(run(), 600); await page.waitForTimeout(11000); out.stale = await busy();
out.errors = errors;
await ctx.close(); await browser.close();
console.log(JSON.stringify(out));
