// Opens the demo fleet at desktop and phone width and prints one JSON line about the first screen: its headline, the
// products and their numbers, the three things that need you, the panel's answers and moving from loop to loop, then the
// same page with no products in its settings.
// Usage: node tests/dashboard.first.mjs <dashboard.html> [video folder]   A video folder records the phone journey there.
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file, video] = process.argv.slice(2), browser = await pw.chromium.launch(), out = {errors: []};
const settle = (p, ms = video ? 900 : 0) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)))).then(() => p.waitForTimeout(ms));
const title = (p) => p.evaluate(() => document.querySelector('.fx-sheet h2 bdi, .fx-sheet h2').firstChild.textContent);
for (const [name, viewport] of [['desk', {width: 1280, height: 900}], ['phone', {width: 390, height: 844}]]) {
  const ctx = await browser.newContext({viewport, ...(video && name === 'phone' && {recordVideo: {dir: video, size: viewport}})}), page = await ctx.newPage();
  page.on('pageerror', (e) => out.errors.push(name + ': ' + e)); page.on('console', (m) => { if (m.type() === 'error') out.errors.push(name + ': ' + m.text()); });
  await page.goto('file://' + file); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await settle(page);
  const o = out[name] = await page.evaluate(() => { const text = (e) => e?.textContent ?? null, all = (s, f = text) => [...document.querySelectorAll(s)].map(f), top = (s) => document.querySelector(s).getBoundingClientRect().top;
    return {lede: text(document.querySelector('.fx-lede')), top: all('.fx-top3 .t bdi'), rest: text(document.querySelector('.fx-rest')),
      products: all('[data-draw="products"] .fx-phead', (b) => { const n = b.querySelector('.fx-pnum'), big = n.querySelector('b'); return [text(b.querySelector('bdi')), big ? text(big) + text(big.nextElementSibling) : text(n), text(n.querySelector('.fx-pstate'))]; }),
      behind: all('[data-draw="behind-scenes"] .fx-phead', (b) => text(b.querySelector('bdi') || b.firstElementChild)),
      needsFirst: top('#needs') < top('[data-draw="products"]'), sideways: document.documentElement.scrollWidth - innerWidth}; });
  await page.click('.fx-top3 .fx-row'); await settle(page);
  o.move = await page.textContent('.fx-top3 .fx-more p');
  await page.click('.fx-top3 .fx-row'); await page.locator('.fx-phead').first().click(); await settle(page);
  const names = await page.$$eval('.fx-names:not([hidden]) .fx-lname bdi', (bs) => bs.map((b) => b.textContent)), walk = o.walk = {names, seen: [], more: []};
  await page.locator('.fx-lname').first().click(); await settle(page); walk.seen.push(await title(page));
  walk.more.push(await page.evaluate(() => document.querySelector('.fx-deep').open));
  await page.click('.fx-deep > summary'); await settle(page);
  await page.click('[data-step="1"]'); await settle(page); walk.seen.push(await title(page));
  walk.more.push(await page.evaluate(() => document.querySelector('.fx-deep').open));
  await page.keyboard.press('ArrowRight'); await settle(page); walk.seen.push(await title(page));
  await page.keyboard.press('ArrowLeft'); await settle(page); walk.back = await title(page);
  await page.locator('.fx-sheet textarea').first().focus(); await page.keyboard.press('ArrowRight'); await settle(page); walk.typing = await title(page) === walk.back;
  await page.click('[data-step="-1"]'); await page.click('[data-step="-1"]'); await settle(page); walk.round = await title(page);
  await page.keyboard.press('Escape'); await settle(page);
  walk.focus = await page.evaluate((n) => document.activeElement.classList.contains('fx-lname') && document.activeElement.querySelector('bdi').textContent === n, walk.round);
  await page.locator('.fx-lname[data-loop="shop-daily-ops"]').click(); await settle(page);
  Object.assign(o, await page.evaluate(() => ({answers: [...document.querySelectorAll('.fx-ans dt')].map((e) => e.textContent), number: document.querySelectorAll('.fx-ans dd > b')[1].textContent})));
  if (name === 'desk') {
    await page.keyboard.press('Escape');
    await page.click('#about-btn'); await settle(page); out.foot = await page.textContent('#foot'); await page.click('#about-btn');
    out.plain = await page.evaluate(() => { dash.data('loops').meta.find((m) => m.label === 'Products').value = '[]'; ['lede', 'products', 'behind-scenes'].forEach((d) => dash.draw(d));
      return {lede: document.querySelector('.fx-lede').textContent, heads: [...document.querySelectorAll('#first h2:not(.fx-lede)')].map((h) => h.textContent)}; });
  }
  await ctx.close();
}
console.log(JSON.stringify(out)); await browser.close();
