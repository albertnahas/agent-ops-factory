// Draws the demo fleet's living faces at phone width: every mood's pose and motion, the variety across loops, the big face
// in a loop's drawer, and the still poses under reduced motion. Prints one JSON line.
// Usage: node tests/dashboard.faces.mjs <dashboard.html>
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const browser = await pw.chromium.launch(), out = {errors: []};
const frames = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))));
const poses = (p) => p.evaluate(() => {
  const host = document.querySelector('.fx-pane:not([hidden])'), anim = (e) => e ? getComputedStyle(e).animationName : null;
  return Object.fromEntries(['ok', 'run', 'fail', 'pause', 'win'].map((f) => {
    const s = face({loop: 'probe', project: 'P', avatar: 'writer'}, 64, {look: 7}, f); host.append(s);
    const o = {cls: s.getAttribute('class'), prop: !!s.querySelector('.prop'), flag: !!s.querySelector('.flag'), zz: !!s.querySelector('.zz'), sparks: s.querySelectorAll('.tw').length,
      eye: anim(s.querySelector('.eye')), glance: anim(s.querySelector('.glance')), body: anim(s.querySelector('.body')), work: anim(s.querySelector('.prop')),
      wave: anim(s.querySelector('.flag')), drift: anim(s.querySelector('.zz')), hop: anim(s), grey: getComputedStyle(s.querySelector('.body')).filter};
    s.remove(); return [f, o];
  }));
});
for (const [name, motion] of [['moving', 'no-preference'], ['still', 'reduce']]) {
  const ctx = await browser.newContext({viewport: {width: 390, height: 844}, reducedMotion: motion}), page = await ctx.newPage(), o = out[name] = {};
  page.on('pageerror', (e) => out.errors.push(name + ': ' + e)); page.on('console', (m) => { if (m.type() === 'error') out.errors.push(name + ': ' + m.text()); });
  await page.goto('file://' + process.argv[2]); await page.waitForFunction(() => dash.data('loops').status === 'ok'); await frames(page);
  o.poses = await poses(page);
  /* every kit in every mood stays on its 16x16 grid, and only a healthy loop's comeback counts as a win */
  o.fits = await page.evaluate(() => { const host = document.querySelector('.fx-pane:not([hidden])'), out = [];
    for (const avatar of Object.keys(KIT)) for (const f of ['ok', 'run', 'fail', 'pause', 'win']) {
      const s = face({loop: 'fit', project: 'P'}, 64, {avatar, look: 7}, f); host.append(s);
      const b = s.querySelector('.body').getBBox(); if (b.x < 0 || b.y < 0 || b.x + b.width > 16 || b.y + b.height > 16) out.push(avatar + ' ' + f); s.remove(); }
    return out; });
  /* within a project no two loops share a shirt while there are shirts to spare, nor a shirt and gear colour after */
  o.clash = await page.evaluate(() => { const by = new Map(), saved = looks(), len = dash.colors.length;
    dash.data('loops').data.forEach((r) => { const p = r.project || ''; by.set(p, [...(by.get(p) || []), shirtOf(saved.get(r.loop)?.look || shirtsOf().get(r.loop), len)]); });
    return [...by].filter(([, v]) => new Set(v.map(([a, b]) => v.length > len ? a + ' ' + b : a)).size < v.length).map(([p]) => p); });
  /* a 70-loop project of one kit: the first 8 wear 8 shirts, the first 56 their own shirt and hat, all 70 their own face;
     and Shuffle on a demo loop lands on a look whose shirt no other loop of its project wears */
  o.big = await page.evaluate(() => { const w = wardrobe(8), ms = [];
    for (let i = 0; i < 70; i++) { const r = {loop: 'w' + i, project: 'P'}, m = w.next(r, 'writer', 1 + pick(r.loop) % 999); ms.push(m); w.wear(r, 'writer', m); }
    const pair = (m) => shirtOf(m, 8).join(' ');
    return {shirts: new Set(ms.slice(0, 8).map((m) => shirtOf(m, 8)[0])).size, pairs: new Set(ms.slice(0, 56).map(pair)).size, faces: new Set(ms).size}; });
  o.shuffle = await page.evaluate(() => { const rows = dash.data('loops').data, r = rows.find((x) => rows.filter((y) => y.project === x.project).length > 2), len = dash.colors.length;
    const worn = new Set(rows.filter((x) => x.project === r.project && x.loop !== r.loop).map((x) => shirtOf(looks().get(x.loop)?.look || shirtsOf().get(x.loop), len)[0]));
    return Array.from({length: 20}, () => { const m = dress(r.loop).next(r, 'writer', 1 + Math.floor(Math.random() * 999)); return worn.has(shirtOf(m, len)[0]); }).every((x) => !x); });
  o.wins = await page.evaluate(() => ['healthy', 'chronic', 'stale', 'missing'].map((status) => mood({loop: 'w', status, history: 'ppfp'})));
  if (name === 'moving') {
    await page.$$eval('.fx-phead[aria-expanded="false"]', (bs) => bs.forEach((b) => b.click()));
    await frames(page);
    Object.assign(o, await page.evaluate(() => {
      const rows = [...document.querySelectorAll('.fx-lname[data-loop]')], faces = rows.map((b) => b.querySelector('.fx-face'));
      const byLoop = new Map(dash.data('loops').data.map((r) => [r.loop, r]));
      return {rows: rows.length, distinct: new Set(faces.map((f) => f.innerHTML)).size, times: new Set(faces.map((f) => f.style.getPropertyValue('--fx-d'))).size,
        failing: rows.filter((b) => ['failing', 'silent'].includes(byLoop.get(b.dataset.loop).status)).every((b) => b.querySelector('.fx-face').classList.contains('fail')),
        sideways: document.documentElement.scrollWidth - innerWidth};
    }));
    await page.click('.fx-lname[data-tone="bad"]'); await frames(page);
    o.hero = await page.evaluate(() => { const h = document.querySelector('.fx-sheet .fx-more > .fx-hero'); return h && {first: h === h.parentNode.firstElementChild, size: h.querySelector('.fx-face').getAttribute('width'), mood: h.querySelector('.fx-mood').textContent, sideways: document.documentElement.scrollWidth - innerWidth}; });
  }
  await ctx.close();
}
console.log(JSON.stringify(out)); await browser.close();
