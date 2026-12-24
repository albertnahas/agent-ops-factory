// Opens the demo fleet's dashboard at phone width and prints one JSON line about the cost window: the first screen's
// figure, what the window says, its lists for 7 and 30 days, a loop opened from it and back, and the page's width.
// Usage: node tests/dashboard.cost.mjs <dashboard.html> [video folder]   A video folder records the journey there.
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file, video] = process.argv.slice(2), size = {width: 390, height: 844};
const browser = await pw.chromium.launch(), ctx = await browser.newContext({viewport: size, ...(video && {recordVideo: {dir: video, size}})});
const page = await ctx.newPage(), errors = [];
page.on('pageerror', (e) => errors.push(String(e)));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
const settle = (ms = 0) => page.evaluate((ms) => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, ms)))), ms);
const pause = video ? 1200 : 0;
const read = () => page.evaluate(() => {
  const money = (t) => +t.replace(/[$,]/g, '');
  const lists = Object.fromEntries([...document.querySelectorAll('.fx-sheet .fx-box[data-kind="cost"]')].filter((b) => b.querySelector('h3'))
    .map((b) => [b.querySelector('h3').textContent, [...b.querySelectorAll('.c')].map((c) => [c.querySelector('.n').textContent, money(c.querySelector('.v').textContent), c.querySelector('small').textContent])]));
  return {title: document.getElementById('sheet-title')?.textContent, big: document.querySelector('.fx-cbig')?.textContent, vs: document.querySelector('.fx-cvs')?.textContent,
    bars: document.querySelectorAll('.fx-bars i').length, now: document.querySelectorAll('.fx-bars i.now').length,
    flags: [...document.querySelectorAll('.fx-box[data-kind="flags"] .fx-fact')].map((p) => p.textContent), lists,
    note: [...document.querySelectorAll('.fx-sheet .fx-cnote')].map((p) => p.textContent).pop(),
    width: document.documentElement.scrollWidth - innerWidth};
});
await page.goto('file://' + file); await page.waitForFunction(() => dash.data('costs').status === 'ok'); await settle(pause);
const out = {pill: await page.textContent('.fx-pcost')};
await page.click('.fx-pcost'); await settle(pause);
out.week = await read();
const scroll = (top) => page.evaluate(([top, smooth]) => document.querySelector('.fx-sheet').scrollTo({top, behavior: smooth ? 'smooth' : 'auto'}), [top, !!video]);
await scroll(99999); await settle(pause * 2);
await page.click('.fx-cseg button:last-child'); await settle(pause);
await page.evaluate(() => document.querySelectorAll('.fx-sheet .fx-cl .fx-foot').forEach((b) => b.click())); await settle();
out.month = await read();
await scroll(0); await settle(pause);
await page.click('.fx-sheet .fx-cl button.c'); await settle(pause);
out.loop = await page.evaluate(() => ({title: document.getElementById('sheet-title').textContent, facts: [...document.querySelectorAll('.fx-sheet .fx-fact')].map((p) => p.textContent)}));
await page.click('.fx-back'); await settle(pause);
out.back = await page.textContent('#sheet-title');
await page.keyboard.press('Escape'); await settle(pause);
out.closed = await page.evaluate(() => !document.querySelector('.fx-sheet'));
await page.click('#tab-factory'); await settle(pause);
out.health = await page.textContent('[data-draw="health-sum"]');
out.errors = errors;
await ctx.close(); await browser.close();
console.log(JSON.stringify(out));
