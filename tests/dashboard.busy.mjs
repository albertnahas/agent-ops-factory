// Opens the demo fleet's dashboard with three loops marked mid-run, as fleet.py marks a launchd job that hasn't ended: one
// within its usual length, one past it whose trust runs out a few seconds in, and one whose trust ran out before the page
// opened. Prints one JSON line: which tiles glow at phone width, then once the second has run out, on the desktop graph
// (zoomed in before that redraw, and still zoomed after it),
// and with reduced motion; the motion each uses, each row's size, page errors and the page's width.
// Usage: node tests/dashboard.busy.mjs <dashboard.html> [video folder]   A video folder records the phone journey there.
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file, video] = process.argv.slice(2), phone = {width: 390, height: 844};
const browser = await pw.chromium.launch(), errors = [];
const runs = {'shop-daily-ops': [-300, 1200, 900], 'blog-writer': [-2400, 4, 600], 'app-reviews': [-7200, -60, 600]};
const open = async (opts) => {
  const ctx = await browser.newContext(opts), page = await ctx.newPage();
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
  /* the marks go in as the page's data is set, before anything draws; times are local, as fleet.py writes them */
  await page.addInitScript(([runs, now]) => {
    const local = (s) => { const d = new Date(now + s * 1000); return new Date(d - d.getTimezoneOffset() * 6e4).toISOString().slice(0, 19); };
    let data;
    Object.defineProperty(window, 'FLEET_RUNNING', {get: () => undefined, set: () => {}});  /* what the build baked in, never running.js */
    Object.defineProperty(window, 'FLEET', {configurable: true, get: () => data, set: (v) => {
      v.loops.rows.forEach((r) => { const m = runs[r.loop]; if (m) Object.assign(r, {running_since: local(m[0]), running_until: local(m[1]), usual_secs: m[2]}); });
      data = v;
    }});
  }, [runs, Date.now()]);
  await page.goto('file://' + file); await page.waitForFunction(() => dash.data('loops').status === 'ok');
  await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
  return {ctx, page};
};
const read = (page) => page.evaluate(() => {
  const busy = [...document.querySelectorAll('.fx-busy')].filter((b) => b.offsetParent);
  const anim = (e) => e ? getComputedStyle(e).animationName : null;
  const first = busy[0], face = first?.querySelector('.fx-face');
  const chip = document.querySelector('.fx-fnode.fx-busy');
  return {pulse: anim(chip), busy: busy.map((b) => b.dataset.loop || b.getAttribute('aria-label')?.split(',')[0]).sort(), faces: document.querySelectorAll('.fx-face.busy').length,
    glow: anim(first), bob: anim(face?.querySelector('.body')), work: anim(face?.querySelector('.prop')), bars: busy.map((b) => b.querySelector('.fx-prog').className).sort(),
    title: document.querySelector('.fx-run')?.title, size: Object.fromEntries([...document.querySelectorAll('.fx-lrow[data-loop]')].map((b) => [b.dataset.loop, b.offsetWidth + 'x' + b.offsetHeight])), width: document.documentElement.scrollWidth - innerWidth};
});
const out = {};
let {ctx, page} = await open({viewport: phone, ...(video && {recordVideo: {dir: video, size: phone}})});
await page.locator('.fx-busy').first().scrollIntoViewIfNeeded();
out.phone = await read(page);
await page.waitForTimeout(5000);
out.later = await read(page);
if (video) { await page.locator('.fx-busy').first().click(); await page.waitForTimeout(2500); }
await ctx.close();
({ctx, page} = await open({viewport: {width: 1280, height: 900}}));
await page.click('#tab-factory'); await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
out.desktop = await read(page);
/* the redraw when a run's trust runs out keeps the graph where the reader left it */
await page.click('[data-cv="in"]'); const zoom = await page.evaluate(() => CV.s); await page.waitForTimeout(5000);
out.desktop.kept = {busy: (await read(page)).busy, zoom: await page.evaluate((z) => CV.s === z, zoom)}; await ctx.close();
({ctx, page} = await open({viewport: phone, reducedMotion: 'reduce'}));
out.still = await read(page); await ctx.close();
out.errors = errors;
await browser.close();
console.log(JSON.stringify(out));
