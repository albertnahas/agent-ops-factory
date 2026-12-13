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
  now: !!document.querySelector('.fx-tl-grid b.now'), canvasStop: document.getElementById('factory-canvas').tabIndex,
  hours: [...document.querySelectorAll('.fx-tl-axis span'), ...document.querySelectorAll('.fx-tl-load i')].map((e) => e.textContent || e.title.split(':').slice(0, 2).join(':')).every((t) => /^[0-9]{2}:00$/.test(t)),
  load: (document.querySelector('.fx-tl-load > div') || {getAttribute: () => null}).getAttribute('aria-label'), key: [...document.querySelectorAll('.fx-tl-key span')].map((s) => s.textContent),
  help: ((h) => h.checkVisibility() ? h.textContent : null)(document.getElementById('layer-help')), sideways: document.documentElement.scrollWidth - innerWidth}));
for (const [name, viewport, timezoneId] of [['desk', {width: 1280, height: 900}, 'Asia/Kolkata'], ['phone', {width: 390, height: 844}, 'Europe/Amsterdam']]) {
  const ctx = await browser.newContext({viewport, timezoneId}), page = await ctx.newPage(), o = out[name] = {};
  await page.clock.install();
  page.on('pageerror', (e) => out.errors.push(name + ': ' + e)); page.on('console', (m) => { if (m.type() === 'error') out.errors.push(name + ': ' + m.text()); });
  await page.goto('file://' + process.argv[2]); await page.clock.resume(); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await frames(page);
  o.loops = await page.evaluate(() => dash.data('loops').data.filter((r) => !['Service', 'Unregistered'].includes(r.project)).length);
  await page.click('#tab-factory'); await frames(page); o.first = await look(page);
  await page.click('.fx-ltog[data-view="timeline"]'); await frames(page); o.timeline = await look(page);
  await page.click('.fx-tl-row'); await frames(page); o.opened = await page.evaluate(() => document.querySelector('.fx-sheet h2') && document.querySelector('.fx-sheet h2').textContent);
  await page.clock.fastForward(61e3); await frames(page);  /* the minute's redraw waits while a drawer is open */
  await page.keyboard.press('Escape'); await frames(page);
  o.focus = await page.evaluate(() => document.activeElement.classList.contains('fx-tl-row'));
  const lane = await page.evaluate(() => document.activeElement.dataset.loop);
  await page.clock.fastForward(61e3); await frames(page);  /* and keeps focus on its lane */
  o.minute = await page.evaluate((l) => document.activeElement.classList.contains('fx-tl-row') && document.activeElement.dataset.loop === l, lane);
  await page.reload(); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await page.click('#tab-factory'); await frames(page);
  o.kept = (await look(page)).lanes > 0;
  /* a silent loop due two days ago: its mark pins to the window's edge and names the day it was due */
  o.late = await page.evaluate(() => { const r = dash.data('loops').data.find((x) => x.loop === 'blog-seo'), d = new Date(Date.now() - 2 * 864e5);
    Object.assign(r, {status: 'silent', next_due: d.toISOString()}); dash.draw('factory');
    const i = document.querySelector('.fx-tl-row[data-loop="blog-seo"] i.late');
    return i && {left: i.style.left, title: i.title, want: 'Due at ' + d.toLocaleString('en-GB', {day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit'}) + ', not run yet'}; });
  await page.click('.fx-ltog[data-view="list"]'); await frames(page); o.list = await look(page);
  await ctx.close();
}
console.log(JSON.stringify(out)); await browser.close();
