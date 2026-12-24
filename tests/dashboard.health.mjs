// Opens the loop-health page (no registry) at phone width and prints one JSON line: what shows, and what the page threw.
// Usage: node tests/dashboard.health.mjs <dashboard.html>
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const browser = await pw.chromium.launch(), page = await browser.newPage({viewport: {width: 390, height: 844}}), errors = [];
page.on('pageerror', (e) => errors.push(String(e)));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
await page.goto('file://' + process.argv[2]); await page.waitForFunction(() => dash.data('loops').status === 'ok');
await page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
console.log(JSON.stringify(await page.evaluate(() => ({title: document.querySelector('h1').innerText, tabs: !document.getElementById('tabs').hidden,
  today: !document.getElementById('today').hidden, loops: document.querySelectorAll('.fx-lname').length, want: dash.data('loops').data.length, jobs: dash.data('loops').data.filter((r) => NOT_LOOP.includes(r.project)).length,
  newLoop: document.querySelectorAll('[data-draw="new-loop"] button').length, sideways: document.documentElement.scrollWidth - innerWidth})).then((o) => ({...o, errors}))));
await browser.close();
