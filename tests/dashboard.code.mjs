// Opens a dashboard, picks each project in the lens at phone width and on the desktop, and prints one JSON line: the
// lens chips, for each pick the code strip's repos and its tiles' numbers, the loops dimmed and bright, the hotspots,
// page errors and how far the page scrolls sideways. Usage: node tests/dashboard.code.mjs <dashboard.html> [shots folder]
// A shots folder gets a screenshot of each view and the phone journey's video.
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file, shots] = process.argv.slice(2), errors = [], out = {};
const browser = await pw.chromium.launch();
for (const [name, viewport] of [['phone', {width: 390, height: 844}], ['desktop', {width: 1280, height: 900}]]) {
  const ctx = await browser.newContext({viewport, ...(shots && name === 'phone' && {recordVideo: {dir: shots, size: viewport}})}), page = await ctx.newPage();
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  await page.goto('file://' + file); await page.waitForFunction(() => dash.data('code').status === 'ok');
  await page.click('#tab-factory'); await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
  const chips = await page.locator('.fx-lens .fx-pill').allTextContents(), views = {};
  for (const chip of chips) {
    await page.locator('.fx-lens .fx-pill', {hasText: new RegExp('^' + chip + '$')}).click();
    await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
    if (shots) { await page.mouse.wheel(0, 0); await page.waitForTimeout(400); await page.screenshot({path: `${shots}/${name}-${chip.replace(/\W+/g, '_')}.png`, fullPage: name === 'desktop'}); }
    views[chip] = await page.evaluate(() => ({
      pressed: document.querySelector('.fx-lens [aria-pressed="true"]')?.textContent,
      repos: [...document.querySelectorAll('.fx-code h2')].map((h) => h.textContent),
      tiles: [...document.querySelectorAll('.fx-dora > div')].slice(0, 4).map((t) => t.children[0].textContent + ': ' + t.children[1].textContent),
      facts: [...document.querySelectorAll('.fx-cfacts > span')].map((x) => x.textContent).join(' | '),
      hot: document.querySelectorAll('.fx-hot li').length, flagged: document.querySelectorAll('.fx-hot .bad').length,
      dim: document.querySelectorAll('.fx-fnode.dim, .fx-lrow.dim').length, bright: document.querySelectorAll('.fx-fnode:not(.dim)[data-tone], .fx-lrow:not(.dim)').length,
      link: location.hash, sideways: document.documentElement.scrollWidth - innerWidth}));
  }
  out[name] = {chips, views};
  await ctx.close();
}
await browser.close();
console.log(JSON.stringify({...out, errors}));
