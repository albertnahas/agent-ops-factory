// Opens a dashboard built from a registry with a Parent column and prints one JSON line: whether the page offers a
// choice of lines, what its help says, the Parent row in a loop's drawer, and how the link after # keeps the pane and
// the project through a refresh.   Usage: node tests/dashboard.tree.mjs <dashboard.html>
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file] = process.argv.slice(2), url = 'file://' + file;
const browser = await pw.chromium.launch(), page = await browser.newPage({viewport: {width: 375, height: 812}}), errors = [];
page.on('pageerror', (e) => errors.push(String(e)));
const settle = () => page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
const at = () => page.evaluate(() => ({hash: (() => { try { return decodeURIComponent(location.hash); } catch (e) { return location.hash; } })(), project: document.getElementById('scope').value,
  feeds: !document.getElementById('feeds').hidden}));
const out = {};
const loaded = () => page.waitForFunction(() => dash.data('loops').status === 'ok').then(settle);
await page.goto(url + '#project=Blog'); await loaded();
out.opened = await at();
await page.click('#tab-factory'); await settle();
out.lines = await page.evaluate(() => ({seg: document.querySelector('.fx-lines').hidden, help: document.getElementById('layer-help').textContent}));
out.drawer = await page.evaluate(() => { FX.stack = [{kind: 'loop', id: 'fix'}]; dash.draw('sheet');
  return [...document.querySelectorAll('.fx-sheet .fx-rels li')].map((li) => [...li.querySelectorAll('.fx-ri')].map((b) => b.getAttribute('aria-label').split(':')[0]).join('+') + ' ' + li.lastChild.textContent); });
await page.keyboard.press('Escape'); await settle();
await page.selectOption('#scope', 'Shop'); await settle();
await page.click('#tab-feeds'); await settle();
out.picked = await at();
await page.reload(); await loaded();
out.reloaded = await at();
await page.selectOption('#scope', ''); await page.click('#tab-today'); await settle();
out.cleared = await at();
await page.goto(url + '#feeds'); await page.reload(); await loaded();
out.old = await at();
await page.goto(url + '#project=%E0%A4%A&x=%'); await page.reload(); await loaded();
out.malformed = await at();
await page.goto(url + '#' + encodeURIComponent('feeds&project=Shop')); await page.reload(); await loaded();
out.encoded = await at();
await page.goto(url + '#project=100%'); await page.reload(); await loaded();
out.percent = await at();
out.roundtrip = await page.evaluate(() => { pickProject('A&B=c'); return location.hash; });
await page.reload(); await loaded();
out.roundtripParam = await page.evaluate(() => dash.params().project);
out.errors = errors;
console.log(JSON.stringify(out));
await browser.close();
