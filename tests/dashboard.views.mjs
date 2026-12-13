// Opens the demo fleet's Factory at desktop and phone width, walks Graph, List and Timeline, and prints one JSON line.
// Usage: node tests/dashboard.views.mjs <dashboard.html>
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const browser = await pw.chromium.launch(), out = {errors: []};
const frames = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
const look = (p) => p.evaluate(() => ({
  views: [...document.querySelectorAll('.fx-ltog[data-view]')].filter((b) => b.checkVisibility()).map((b) => b.textContent + ':' + b.getAttribute('aria-pressed')),
  lines: document.querySelector('.fx-lines').checkVisibility(), graph: !!document.querySelector('#factory .fx-fcols'),
  routes: document.querySelectorAll('#factory .fx-route').length, lanes: document.querySelectorAll('.fx-tl-row').length,
  named: [...document.querySelectorAll('.fx-tl-row')].every((b) => b.getAttribute('aria-label').startsWith(b.querySelector('bdi').textContent + ', ')),
  now: !!document.querySelector('.fx-tl-grid b.now'), key: [...document.querySelectorAll('.fx-tl-key span')].map((s) => s.textContent),
  help: ((h) => h.checkVisibility() ? h.textContent : null)(document.getElementById('layer-help')), sideways: document.documentElement.scrollWidth - innerWidth}));
for (const [name, viewport] of [['desk', {width: 1280, height: 900}], ['phone', {width: 390, height: 844}]]) {
  const ctx = await browser.newContext({viewport}), page = await ctx.newPage(), o = out[name] = {};
  page.on('pageerror', (e) => out.errors.push(name + ': ' + e)); page.on('console', (m) => { if (m.type() === 'error') out.errors.push(name + ': ' + m.text()); });
  await page.goto('file://' + process.argv[2]); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await frames(page);
  o.loops = await page.evaluate(() => dash.data('loops').data.filter((r) => !['Service', 'Unregistered'].includes(r.project)).length);
  await page.click('#tab-factory'); await frames(page); o.first = await look(page);
  await page.click('.fx-ltog[data-view="timeline"]'); await frames(page); o.timeline = await look(page);
  await page.click('.fx-tl-row'); await frames(page); o.opened = await page.evaluate(() => document.querySelector('.fx-sheet h2') && document.querySelector('.fx-sheet h2').textContent);
  await page.keyboard.press('Escape'); await frames(page);
  o.focus = await page.evaluate(() => document.activeElement.classList.contains('fx-tl-row'));
  await page.reload(); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await page.click('#tab-factory'); await frames(page);
  o.kept = (await look(page)).lanes > 0;
  await page.click('.fx-ltog[data-view="list"]'); await frames(page); o.list = await look(page);
  await ctx.close();
}
console.log(JSON.stringify(out)); await browser.close();
