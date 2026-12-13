// Opens the demo fleet at desktop and phone width, tries search on Today and clears reports on the Review tab, and prints one JSON line.
// Usage: node tests/dashboard.review.mjs <dashboard.html>
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const browser = await pw.chromium.launch(), out = {errors: []};
const frames = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
const today = (p) => p.evaluate(() => ({
  pane: document.querySelector('.fx-tab[aria-selected="true"]').dataset.pane, focused: document.activeElement.id, q: document.getElementById('find').value,
  loops: [...document.querySelectorAll('#loop-groups .fx-row[data-loop]')].map((b) => b.dataset.loop),
  attn: [...document.querySelectorAll('#needs [data-attn] .fx-lrow')].map((b) => b.dataset.loop),
  empty: [...document.querySelectorAll('#loop-groups .fx-empty, #needs .fx-empty, #needs > p.fx-muted')].map((e) => e.textContent),
  glance: document.querySelector('.fx-gl').textContent, sideways: document.documentElement.scrollWidth - innerWidth}));
const review = (p) => p.evaluate(() => ({
  badge: document.querySelector('[data-draw="review-count"]').textContent, days: [...document.querySelectorAll('#review-list > h3')].map((h) => h.textContent),
  rows: document.querySelectorAll('#review-list [data-review="ok"]').length, read: document.querySelectorAll('#review-list [data-review="undo"]').length,
  gist: [...document.querySelectorAll('#review-list .fx-review > li')].every((li) => li.querySelectorAll('.gist li').length === 3),
  focus: document.activeElement.dataset.review || document.activeElement.id, focusKey: document.activeElement.dataset.key,
  shared: [...document.querySelectorAll('#review-list .fx-review > li')].map((li) => li.querySelectorAll('.who').length).filter((n) => n > 1).length, label: (document.querySelector('[data-review]') || {}).ariaLabel,
  more: (document.querySelector('#review-list .fx-more-link') || {}).textContent, sideways: document.documentElement.scrollWidth - innerWidth}));
for (const [name, viewport] of [['desk', {width: 1280, height: 900}], ['phone', {width: 390, height: 844}]]) {
  const ctx = await browser.newContext({viewport}), page = await ctx.newPage(), o = out[name] = {};
  page.on('pageerror', (e) => out.errors.push(name + ': ' + e)); page.on('console', (m) => { if (m.type() === 'error') out.errors.push(name + ': ' + m.text()); });
  await page.goto('file://' + process.argv[2]); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await frames(page);
  o.all = await today(page);
  await page.click('#tab-factory'); await frames(page);
  await page.keyboard.press('ControlOrMeta+k'); await frames(page); o.key = await today(page);
  await page.keyboard.type('growth'); await frames(page); o.growth = await today(page);
  await page.fill('#find', 'zzzz'); await frames(page); o.none = await today(page);
  await page.keyboard.press('Escape'); await frames(page); o.cleared = await today(page);
  await page.click('#loop-groups .fx-row[data-loop]'); await frames(page);
  await page.keyboard.press('/'); await frames(page); o.drawer = await page.evaluate(() => ({sheet: !!document.querySelector('.fx-sheet'), focused: document.activeElement.id}));
  await page.keyboard.press('Escape'); await frames(page);
  await page.click('#tab-review'); await frames(page); o.first = await review(page);
  await page.click('#review-list [data-review="ok"]'); await frames(page); o.one = await review(page);
  await page.reload(); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await page.click('#tab-review'); await frames(page); o.kept = await review(page);
  o.hash = await page.evaluate(() => location.hash);
  await page.click('#review-list .fx-more-link'); await frames(page); o.shown = await review(page);
  const back = await page.getAttribute('#review-list [data-review="undo"]', 'data-key');
  await page.click('#review-list [data-review="undo"]'); await frames(page); o.undone = {...await review(page), want: back};
  o.feeds = await page.evaluate(() => { const r = feedTalk(dash.data('talk').data).filter((e) => e.kind === 'report'); return r.length === new Set(r.map((e) => e.loop)).size; });
  if (name === 'desk') {  /* the expanded graph lets Cmd+K through to Today */
    await page.click('#tab-factory'); await frames(page); await page.evaluate(() => expand(true)); await frames(page);
    await page.keyboard.press('ControlOrMeta+k'); await frames(page);
    o.big = await page.evaluate(() => ({pane: FX.pane, focused: document.activeElement.id, inert: !!document.getElementById('find').closest('[inert]')}));
  }
  await ctx.close();
}
/* a browser that keeps nothing still clears for the page's life; a reader behind the builder's time zone sees today's reports as Today */
{
  const day = new Date().toISOString().slice(0, 10), ctx = await browser.newContext({viewport: {width: 390, height: 844}, timezoneId: 'Pacific/Honolulu'}), page = await ctx.newPage();
  page.on('pageerror', (e) => out.errors.push('odd: ' + e));
  await page.addInitScript(() => { Storage.prototype.getItem = Storage.prototype.setItem = () => { throw new Error('blocked'); }; });
  await page.clock.setFixedTime(new Date(day + 'T08:00:00Z'));
  await page.goto('file://' + process.argv[2]); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await page.click('#tab-review'); await frames(page);
  const first = await review(page); await page.click('#review-list [data-review="ok"]'); await frames(page);
  out.odd = {first, one: await review(page)};
  await ctx.close();
}
console.log(JSON.stringify(out)); await browser.close();
