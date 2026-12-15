// Opens a built dashboard.html in headless Chromium and prints one JSON line: how long the page takes to load, draw the
// Factory graph, show its Checks lines and switch scope, what the page threw, and what each part shows: Needs you, the
// phone's route list, a loop's drawer, its Mission and its conversation, the loop form, Feeds, Fleet health and the Improver.
// Usage: node tests/dashboard.check.mjs <dashboard.html> [scope]   SHOTS=<dir> also saves phone-width screenshots of a
// loop's drawer, Fleet health and the Improver there.   Exits 2 when Playwright is missing (set PLAYWRIGHT to its
// index.mjs if it isn't installed where node finds it).
const pw = await import(process.env.PLAYWRIGHT || 'playwright').catch(() => null);
if (!pw) { console.error('playwright not found'); process.exit(2); }
const [file, scope = ''] = process.argv.slice(2);
const browser = await pw.chromium.launch();
const phone = {width: 375, height: 812}, desk = {width: 1200, height: 900};
const page = await browser.newPage({viewport: phone});
const errors = [];
page.on('pageerror', (e) => errors.push(String(e)));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
/* two frames, then any finite animation done (the drawer slides in), so a measure sees where things land */
const frames = () => page.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)))
  .then(() => Promise.all(document.getAnimations().filter((a) => a.effect.getTiming().iterations !== Infinity).map((a) => a.finished.catch(() => {})))));
const timed = async (f) => { const t = Date.now(); await f(); await frames(); return Date.now() - t; };
/* the pointer moves off first: Escape hides a tip the pointer rests on before it closes the drawer */
const close = async () => { await page.mouse.move(0, 0); await page.keyboard.press('Escape'); await frames(); };
const sheetText = () => page.evaluate(() => [...document.querySelectorAll('.fx-sheet p')].map((p) => p.textContent));
/* every loop's drawer and its row expansion draw without throwing, whatever the builder left empty */
const every = async () => page.evaluate(() => { const bad = [], rows = dash.data('loops').data;
  for (const r of rows) { try { FX.stack = [{kind: 'loop', id: r.loop}]; dash.draw('sheet'); loopMore(r)(document.createElement('div')); } catch (e) { bad.push(r.loop + ': ' + e); } }
  FX.stack = []; dash.draw('sheet'); return [bad, rows.length]; });
const ms = {};
ms.load = await timed(async () => { await page.goto('file://' + file); await page.waitForFunction(() => dash.data('loops').status === 'ok'); });

/* Needs you, first on Today: what needs a look, capped, each with a Fix that copies a prompt, then every waiting item,
   dated or not; the glance's Waiting tile counts them */
const attention = await page.evaluate(() => document.querySelectorAll('#needs [data-attn] .fx-lrow').length);
const waiting = await page.evaluate(() => ({
  badge: +(document.querySelectorAll('.fx-gl')[1]?.querySelector('b')?.textContent || 0),
  rows: document.querySelectorAll('#needs .fx-row:not(.fx-lrow)').length,
  invalid: /Invalid Date|NaN/.test(document.querySelector('#needs').textContent),
  fix: document.querySelectorAll('#needs [data-attn] li.fx-side .fx-btn[title]').length,
  glance: [...document.querySelectorAll('.fx-gl > small:first-child')].map((e) => e.textContent),
}));
/* a loop opened from Needs you opens its drawer; Escape closes it */
const back = {};
if (attention) {
  await page.click('#needs [data-attn] .fx-lrow'); await frames();
  back.loop = await page.textContent('.fx-sheet h2');
  await close();
  back.closed = !await page.locator('.fx-sheet').count();
}

/* acting on a waiting item, with the test store only: Extend (1 day unless picked) shows the new date at once, before the
   store has it; Undo takes it back; a decision's Dismiss asks once more; a dismissed item goes; what waits says since when;
   a result the queue had changed under says to act again; an applied dismiss stays hidden */
const acts = {offered: await page.evaluate(() => !!window.FLEET.store)};
if (acts.offered) {
  const rowSel = (t) => `#needs li:has(> .fx-row:has-text("${t}"))`;
  const state = (t) => page.evaluate((t) => {
    const li = [...document.querySelectorAll('#needs li')].find((x) => x.querySelector(':scope > .fx-row .t bdi')?.textContent === t), q = (s) => [...document.querySelectorAll(s)].map((e) => e.textContent);
    return {due: li?.querySelector('.r')?.textContent ?? null,
      chips: li ? [...li.querySelectorAll('.fx-days .fx-ltog')].map((b) => b.textContent + ':' + b.getAttribute('aria-pressed')) : [],
      label: li?.querySelector('[data-extend]')?.textContent ?? null, confirm: li?.querySelector('p.warn')?.textContent ?? null,
      titles: q('#needs .fx-row:not(.fx-lrow) .t bdi'), side: li ? [...li.querySelectorAll(':scope > .fx-acts .fx-btn')].map((b) => b.getAttribute('aria-label') || b.textContent) : [], pending: document.querySelector('.fx-box[data-kind="pending"] > p:not(.warn)')?.textContent ?? null,
      late: q('.fx-pend li.warn'), store: Object.values(FLEET.store.actions), saved: dash.data('actions').data.length, badge: document.querySelectorAll('.fx-gl')[1]?.querySelector('b')?.textContent ?? null};
  }, t);
  const day = (n, from) => page.evaluate(([n, from]) => { const t = new Date().toLocaleDateString('en-CA'), d = new Date((from > t ? from : t) + 'T12:00'); d.setDate(d.getDate() + n); return d.toLocaleDateString('en-CA'); }, [n, from]);
  /* the stand-in store lands a write 100 ms after it resolves: wait until it holds n rows, however slow the machine */
  const settle = (n) => page.waitForFunction((n) => dash.data('actions').data.length === n, n, {timeout: 10000}).catch(() => {});
  if (await page.evaluate(() => FLEET.store.readonly)) {
    /* a viewer who can't write: a pending action shows what was done, with nothing to press */
    await page.click(rowSel('Renew the domain') + ' > .fx-row'); await frames();
    acts.readonly = await page.evaluate(() => ({controls: document.querySelectorAll('#needs [data-undo], #needs [data-extend], #needs [data-dismiss], #needs [data-extend-row], #needs [data-dismiss-row]').length,
      pending: document.querySelector('.fx-box[data-kind="pending"] .fx-pend li')?.textContent ?? null}));
  } else {
  acts.first = await state('Renew the domain');
  await page.click(rowSel('Renew the domain') + ' > .fx-row'); await frames();
  acts.opened = await state('Renew the domain');
  const due0 = await page.evaluate(() => FLEET.waiting.rows.find((r) => r.title === 'Renew the domain').due);
  acts.want1 = await day(1, due0); acts.want3 = await day(3, due0);
  /* the press and the look in one step, so the stand-in store can't have landed the row yet */
  acts.extendedAt = await page.evaluate(() => {
    const row = () => [...document.querySelectorAll('#needs li')].find((x) => x.querySelector(':scope > .fx-row .t bdi')?.textContent === 'Renew the domain');
    row().querySelector('[data-extend]').click();
    return {saved: dash.data('actions').data.length, due: row()?.querySelector('.r')?.textContent ?? null}; });
  acts.extended = await state('Renew the domain');
  await settle(1); acts.extendedSaved = await state('Renew the domain');
  await page.click('.fx-pend [data-undo]'); acts.undone = await state('Renew the domain');
  await settle(0); acts.undoneSaved = await state('Renew the domain');
  await page.click(rowSel('Renew the domain') + ' .fx-days [data-days="3"]'); await page.click(rowSel('Renew the domain') + ' [data-extend]'); await settle(1);
  acts.three = await state('Renew the domain');
  await page.click('.fx-pend [data-undo]'); await settle(0);
  /* the row's own buttons, the row shut: +1d extends by a day, a decision's Dismiss opens it to ask */
  const focusIs = () => page.evaluate(() => { const e = document.activeElement; return e?.closest('#needs li.fx-side > .fx-acts') ? (e.dataset.undo ? 'undo' : e.dataset.extendRow != null ? 'extend' : 'other') : null; });
  acts.rowExtendAt = await page.evaluate(() => { [...document.querySelectorAll('#needs li')].find((x) => x.querySelector(':scope > .fx-row .t bdi')?.textContent === 'Send the invoice').querySelector('[data-extend-row]').click();
    return document.querySelectorAll('.fx-gl')[1].querySelector('b').textContent; });
  acts.rowFocus = await focusIs();
  await settle(1); acts.rowExtend = await state('Send the invoice');
  await page.click(rowSel('Send the invoice') + ' > .fx-acts [data-undo]'); acts.rowUndoFocus = await focusIs(); await settle(0);
  await page.click(rowSel('Pick a price') + ' > .fx-acts [data-dismiss-row]'); acts.rowAsk = await state('Pick a price');
  await page.click(rowSel('Pick a price') + ' .fx-wact .fx-btn:not([data-confirm])'); await frames();
  await page.click(rowSel('Pick a price') + ' [data-dismiss]'); acts.asked = await state('Pick a price');
  acts.askFocus = await page.evaluate(() => !!document.activeElement?.hasAttribute('data-confirm'));
  await page.click(rowSel('Pick a price') + ' [data-confirm]'); await settle(1); acts.dropped = await state('Pick a price');
  await page.click(rowSel('Send the invoice') + ' > .fx-row'); await frames();
  await page.click(rowSel('Send the invoice') + ' [data-dismiss]'); await settle(2); acts.two = await state('Send the invoice');
  const wide = () => page.evaluate(() => Math.max(document.body.scrollWidth - document.body.clientWidth,
    ...[...document.querySelectorAll('#needs *')].map((e) => e.getBoundingClientRect().right - innerWidth)));
  acts.overflow = await wide();
  if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/waiting-actions.png'});
  const size = page.viewportSize(); await page.setViewportSize({width: 1280, height: 900}); await frames();
  acts.deskOverflow = await wide();
  await page.setViewportSize(size); await frames();
  }
  await close();
}


/* renaming a loop and shuffling its face, with the test store: the editor opens on the name with the face drawn big;
   Shuffle draws another; a name another loop has says so and saves nothing; Save shows the new name and handle at once,
   in the drawer and the list, as one loop action, and stays out of the queue's waiting line; Undo takes it back. A viewer
   who can't write gets no editor */
const look = {};
if (acts.offered) {
  await page.locator('#loop-groups .fx-row[data-loop="ops-a"]').first().click(); await frames();
  if (await page.evaluate(() => FLEET.store.readonly)) look.readonly = await page.locator('.fx-sheet [data-edit-look]').count();
  else {
    const svg = () => page.evaluate(() => document.querySelector('.fx-look-face svg')?.innerHTML ?? null);
    const named = () => page.evaluate(() => ({h2: document.querySelector('.fx-sheet h2')?.textContent, at: document.querySelector('.fx-sheet h2 .fx-id')?.textContent ?? null,
      row: document.querySelector('#loop-groups .fx-row[data-loop="ops-a"] bdi')?.textContent, store: Object.values(FLEET.store.actions).filter((a) => a.action === 'loop'),
      lines: [...document.querySelectorAll('.fx-sheet [data-kind="look"] p')].map((p) => p.textContent), queue: [...document.querySelectorAll('.fx-pend li')].map((li) => li.textContent)}));
    await page.click('.fx-sheet [data-edit-look]'); await frames();
    if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/rename-editor.png'});
    look.before = await svg(); look.focus = await page.evaluate(() => document.activeElement?.dataset.look ?? null);
    await page.click('.fx-sheet [data-shuffle]'); look.after = await svg();
    if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/rename-shuffled.png'});
    await page.fill('.fx-sheet [data-look="name"]', 'shop1'); await page.click('.fx-sheet [data-save]'); await frames();
    look.clash = await page.evaluate(() => ({err: document.querySelector('.fx-look p.warn')?.textContent ?? null, saved: Object.values(FLEET.store.actions).filter((a) => a.action === 'loop').length}));
    await page.fill('.fx-sheet [data-look="name"]', 'Night owl'); await page.fill('.fx-sheet [data-look="handle"]', '@Owl');
    await page.fill('.fx-sheet [data-look="stands"]', 'Overnight Watch'); await page.click('.fx-sheet [data-save]'); await frames();
    look.unspelt = await page.evaluate(() => ({err: document.querySelector('.fx-look p.warn')?.textContent ?? null, saved: Object.values(FLEET.store.actions).filter((a) => a.action === 'loop').length}));
    await page.fill('.fx-sheet [data-look="stands"]', 'Overnight Watch Lead'); await page.click('.fx-sheet [data-save]'); await frames();
    look.at = await named();
    await page.waitForFunction(() => dash.data('actions').data.some((a) => a.action === 'loop'), null, {timeout: 10000}).catch(() => {});
    look.saved = await named();
    look.overflow = await page.evaluate(() => Math.max(document.body.scrollWidth - document.body.clientWidth, ...[...document.querySelectorAll('.fx-sheet *')].map((e) => e.getBoundingClientRect().right - innerWidth)));
    if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/rename-saved.png'});
    await page.click('.fx-sheet [data-kind="look"] [data-undo]');
    await page.waitForFunction(() => !dash.data('actions').data.some((a) => a.action === 'loop'), null, {timeout: 10000}).catch(() => {});
    look.undone = await named();
  }
  await close();
}

/* notes on a loop, with the test store: Feeds has a box that picks a loop and says who gets the note; Leave note shows it at
   once in the feed as not sent yet and saves one note row; the loop's drawer shows it in its conversation with an Undo and
   leaves one of its own; Undo takes one back. A viewer who can't write gets no box */
const notes = {};
if (acts.offered) {
  await page.click('#tab-feeds'); await frames();
  if (await page.evaluate(() => FLEET.store.readonly)) notes.readonly = await page.locator('#feeds .fx-note textarea').count();
  else {
    const settle = (n) => page.waitForFunction((n) => dash.data('actions').data.filter((a) => a.action === 'note').length === n, n, {timeout: 10000}).catch(() => {});
    notes.box = await page.evaluate(() => ({hint: document.querySelector('#feeds .fx-note .fx-muted')?.textContent, disabled: document.querySelector('#feeds .fx-note [data-leave]')?.disabled}));
    await page.selectOption('#feeds .fx-note select', 'shop1');
    await page.fill('#feeds .fx-note textarea', 'Hold the launch a week'); await page.click('#feeds .fx-note [data-leave]'); await frames();
    const feed = () => page.evaluate(() => ({feed: [...document.querySelectorAll('#feeds .fx-post')].map((li) => [li.querySelector('.h').textContent, li.querySelector('p').textContent, li.querySelector('.r span').textContent].join('|')),
      store: Object.values(FLEET.store.actions).filter((a) => a.action === 'note'), cleared: document.querySelector('#feeds .fx-note textarea').value === '', queue: [...document.querySelectorAll('.fx-pend li')].map((li) => li.textContent).filter((t) => t.includes('Hold the launch'))}));
    notes.at = await feed(); await settle(1); notes.saved = await feed();
    notes.saved.store = notes.saved.store.map(({key, action, text}) => ({key, action, text}));
    if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/note-feed.png'});
    await page.locator('#feeds .fx-post .fx-name', {hasText: 'shop1'}).first().click(); await frames();
    notes.drawer = await page.evaluate(() => ({bubbles: [...document.querySelectorAll('.fx-sheet .fx-bubble p')].map((p) => p.textContent), undo: !!document.querySelector('.fx-sheet .fx-bubble [data-undo]')}));
    await page.fill('.fx-sheet [data-note]', 'And skip the email'); await page.click('.fx-sheet [data-leave]'); await settle(2);
    notes.drawn = {store: (await page.evaluate(() => Object.values(FLEET.store.actions))).filter((a) => a.action === 'note').sort((a, b) => a.at.localeCompare(b.at)).map((a) => a.text)};
    notes.overflow = await page.evaluate(() => Math.max(document.body.scrollWidth - document.body.clientWidth, ...[...document.querySelectorAll('.fx-sheet *')].map((e) => e.getBoundingClientRect().right - innerWidth)));
    if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/note-drawer.png'});
    await page.evaluate(() => [...document.querySelectorAll('.fx-sheet .fx-bubble')].find((b) => b.querySelector('p').textContent === 'Hold the launch a week').querySelector('[data-undo]').click());
    await settle(1);
    notes.undone = {store: (await page.evaluate(() => Object.values(FLEET.store.actions))).filter((a) => a.action === 'note').map((a) => a.text)};
  }
  await close();
}

/* the loop form, from New loop: its fields in order, then a prompt from filling every field one way (text "v-<id>", a
   longtext "a" and "b" on two lines, a repeat "x" and "y", each choice's first option, numbers left at their default) */
const fill = () => page.evaluate(() => {
  const set = (i, v) => { i.value = v; i.dispatchEvent(new Event('input')); };
  for (const q of document.querySelectorAll('.fx-sheet .fx-q')) {
    const radio = q.querySelector('input[type=radio]:not([value=""])'); if (radio) { radio.click(); continue; }
    const sel = q.querySelector('select'); if (sel) { sel.value = sel.options[sel.options.length - 1].value; sel.dispatchEvent(new Event('change')); set(q.querySelector('input.fx-input'), 'v-' + q.dataset.q); continue; }
    const i = q.querySelector('.fx-input'); if (!i || i.readOnly || i.type === 'number') continue;
    set(i, i.placeholder === 'One per line' ? 'x\ny' : i.tagName === 'TEXTAREA' ? 'a\nb' : 'v-' + q.dataset.q);
  }
});
const built = async () => { await page.click('.fx-sheet .fx-form-body > .fx-btn'); await frames();
  return page.evaluate(() => ({prompt: document.querySelector('.fx-sheet .fx-built .fx-prompt')?.textContent ?? null, copy: !!document.querySelector('.fx-sheet .fx-built .fx-btn'),
    founder: document.querySelectorAll('.fx-sheet .fx-founder').length, missing: document.querySelectorAll('.fx-sheet [data-missing]').length})); };
const fields = () => page.evaluate(() => [...document.querySelectorAll('.fx-sheet .fx-q')].map((q) => q.dataset.q));
const form = {offered: await page.locator('[data-draw="new-loop"] .fx-btn').count()};
if (form.offered) {
  await page.click('[data-draw="new-loop"] .fx-btn'); await frames();
  form.skill = await page.evaluate(() => document.querySelector('.fx-sheet .fx-prompt')?.textContent ?? null);
  form.projects = await page.evaluate(() => [...document.querySelectorAll('.fx-sheet [data-q="project"] option')].map((o) => o.textContent));
  form.fields = await fields(); form.empty = await built(); await fill(); form.new = await built();
  form.overflow = await page.evaluate(() => document.body.scrollWidth - document.body.clientWidth);
  await close();
  await page.locator('#loop-groups .fx-row[data-loop]').first().click(); await frames();
  await page.click('.fx-sheet .fx-btn:has-text("Change this loop")'); await frames();
  form.loop = await page.inputValue('.fx-sheet [data-q="loop"] .fx-input');
  form.editFields = await fields(); await fill(); form.edit = await built();
  await close();
}

const [everyBad, everyCount] = await every();

/* Feeds: each dated line once, no unknown sender; a name opens the loop's drawer with its Orders now and Conversation */
await page.click('#tab-feeds'); await frames();
const talk = await page.evaluate(() => ({rows: document.querySelectorAll('#feeds .fx-post').length, names: document.querySelectorAll('#feeds .fx-name').length,
  unknown: /unknown/.test(document.querySelector('#feeds').textContent),
  links: {prs: [...document.querySelectorAll('#feeds .fx-pr')].map((a) => [a.dataset.state, a.textContent, a.href, a.title].join(' ')),
    sources: [...document.querySelectorAll('#feeds .fx-post .fx-ext')].map((a) => a.title)}}));
if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/feeds.png'});
/* Feeds filters: a chip per kind of post with its count; off hides those posts, the choice survives a reload, all off says so */
const chips = () => page.evaluate(() => ({chips: [...document.querySelectorAll('#feeds [data-feed]')].map((b) => b.textContent + ':' + b.getAttribute('aria-pressed')),
  rows: document.querySelectorAll('#feeds .fx-post').length, kinds: [...document.querySelectorAll('#feeds .fx-post .k')].map((k) => k.textContent.replace(/^ · /, '')),
  empty: document.querySelector('#feeds .fx-empty')?.textContent ?? null}));
talk.filters = {first: await chips()};
if (talk.filters.first.chips.length) {
  await page.click('#feeds [data-feed="messages"]'); await frames(); talk.filters.off = await chips();
  talk.filters.focus = await page.evaluate(() => document.activeElement?.dataset.feed ?? null);
  await page.reload(); await page.waitForFunction(() => dash.data('talk').status === 'ok'); await page.click('#tab-feeds'); await frames(); talk.filters.reloaded = await chips();
  for (const id of ['asks', 'orders']) { await page.click(`#feeds [data-feed="${id}"]`); await frames(); }
  talk.filters.none = await chips();
  for (const id of ['asks', 'orders', 'messages']) { await page.click(`#feeds [data-feed="${id}"]`); await frames(); }
  talk.filters.back = await chips();
}
/* the attention grid, the posts moved into its window a day apart: a row a project, the one with something waiting on you
   first; a cell as strong as its loudest item; a click opens that day's posts and waiting items in the drawer, Escape returns to the cell */
const was = await page.evaluate(() => { const rows = dash.data('talk').data.filter((e) => e.at), ats = rows.map((e) => e.at);
  rows.forEach((e, i) => { const d = new Date(); d.setHours(12, 0, 0, 0); d.setDate(d.getDate() - i); e.at = d.toLocaleDateString('en-CA') + e.at.slice(10); }); dash.draw('feed'); return ats; });
await frames();
talk.grid = await page.evaluate(() => ({project: dash.params().project || '', rows: [...document.querySelectorAll('#feeds .fx-grows bdi')].map((b) => b.textContent),
  cells: [...document.querySelectorAll('#feeds button.fx-gcell')].map((c) => c.getAttribute('aria-label').replace(/, \d+ \w+:/, ':') + ' ' + c.style.getPropertyValue('--p')),
  key: document.querySelector('#feeds .fx-gkey')?.textContent ?? null}));
if (talk.grid.cells.length) {
  await page.locator('#feeds button.fx-gcell').first().hover(); await page.waitForTimeout(250);
  talk.grid.tip = await page.evaluate(() => !document.querySelector('.fx-tip').hidden && document.querySelector('.fx-tip b').textContent);
  await page.locator('#feeds button.fx-gcell').first().click(); await frames();
  talk.grid.sheet = await page.evaluate(() => ({title: document.querySelector('.fx-sheet h2')?.textContent, posts: document.querySelectorAll('.fx-sheet .fx-post').length,
    items: document.querySelectorAll('.fx-sheet .fx-more > .fx-list > li').length,
    focus: document.activeElement?.getAttribute('aria-label')}));
  await page.keyboard.press('Escape'); await frames();
  talk.grid.back = await page.evaluate(() => document.activeElement?.classList.contains('fx-gcell'));
  /* a redraw of the feed, before or after the drawer closes, leaves focus on the same cell */
  const cell = () => page.evaluate(() => document.activeElement?.classList.contains('fx-gcell') && document.activeElement.getAttribute('aria-label'));
  const first = await cell();
  await page.evaluate(() => dash.draw('feed')); await frames(); talk.grid.afterRedraw = await cell() === first;
  await page.keyboard.press('Enter'); await frames(); await page.evaluate(() => dash.draw('feed')); await page.keyboard.press('Escape'); await frames();
  talk.grid.redrawThenClose = await cell() === first;
}
await page.evaluate((ats) => { dash.data('talk').data.filter((e) => e.at).forEach((e, i) => { e.at = ats[i]; }); dash.draw('feed'); }, was);
await frames();
if (talk.names) {
  await page.locator('#feeds .fx-name').first().click(); await frames();
  Object.assign(talk, await page.evaluate(() => ({sheet: document.querySelector('.fx-sheet h2')?.textContent ?? null,
    sections: [...document.querySelectorAll('.fx-sheet .fx-sec')].map((b) => b.textContent), bubbles: document.querySelectorAll('.fx-sheet .fx-bubble').length,
    focus: document.activeElement?.getAttribute('aria-label') ?? null,
    overflow: Math.max(...[...document.querySelectorAll('.fx-sheet *')].map((e) => e.getBoundingClientRect().right)) - innerWidth,
    inView: ((b) => b.top >= 0 && b.top < innerHeight)(document.querySelector('.fx-sheet').getBoundingClientRect()),
    inert: [...document.body.children].filter((e) => !e.contains(document.querySelector('.fx-sheet'))).every((e) => e.inert)})));
  /* the composer writes a prompt for that loop; the page sends nothing */
  await page.fill('.fx-sheet .fx-compose textarea', 'Hold prices until Monday');
  talk.compose = await page.evaluate(() => document.querySelector('.fx-sheet .fx-compose .fx-btn')?.title ?? null);
  await page.keyboard.press('Tab'); await page.keyboard.press('Tab'); await page.keyboard.press('Tab');
  talk.trapped = await page.evaluate(() => !!document.activeElement?.closest('.fx-sheet'));
  const size = page.viewportSize(); await page.setViewportSize({...size, height: 160}); await frames();  /* short, so the drawer scrolls */
  await page.evaluate(() => { document.querySelector('.fx-sheet').scrollTop = 40; dash.draw('sheet'); });
  talk.redraw = await page.evaluate(() => ({focus: !!document.activeElement?.closest('.fx-sheet'), top: document.querySelector('.fx-sheet').scrollTop}));
  await page.setViewportSize(size); await frames();
  if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/loop-drawer.png'});
  await close();
  /* a relation icon's tip, focused from the keyboard: Escape hides the tip and keeps the drawer, a second Escape closes it */
  await page.locator('#feeds .fx-name').first().click(); await frames();
  if (await page.locator('.fx-sheet .fx-ri').count()) {
    await page.locator('.fx-sheet .fx-ri').first().focus(); await page.keyboard.press('Tab'); await page.keyboard.press('Shift+Tab');
    const tip = () => page.evaluate(() => [...document.querySelectorAll('.fx-sheet .fx-ri-tip')].some((t) => getComputedStyle(t).visibility === 'visible'));
    talk.tip = {shown: await tip()}; await page.keyboard.press('Escape'); await frames();
    Object.assign(talk.tip, {hidden: !await tip(), open: !!await page.locator('.fx-sheet').count()});
    /* a tip shown by the pointer resting on its icon: Escape hides it too, and the drawer stays */
    await page.locator('.fx-sheet .fx-ri').first().hover(); await frames(); talk.tip.hover = await tip();
    await page.keyboard.press('Escape'); await frames();
    Object.assign(talk.tip, {hoverHidden: !await tip(), hoverOpen: !!await page.locator('.fx-sheet').count()});
  }
  await close();
  talk.closed = await page.evaluate(() => !document.querySelector('.fx-sheet') && ![...document.body.querySelectorAll('[inert]')].length && !!document.activeElement?.closest('#feeds'));
  /* opened from the feed's last name in a short window, the page scrolled: the whole drawer is in view, the page no wider */
  await page.setViewportSize({...size, height: 300}); await page.locator('#feeds .fx-name').last().click(); await frames();
  talk.deep = await page.evaluate(() => ({scrolled: document.body.scrollTop > 0, page: document.body.scrollWidth - document.body.clientWidth,
    fits: ((b) => b.top >= 0 && b.bottom <= innerHeight)(document.querySelector('.fx-sheet').getBoundingClientRect())}));
  await close(); await page.setViewportSize(size); await frames();
}

/* a loop's drawer at phone width: its Mission first, a long one cut with Read all, and none for a loop without one; the
   Conversation's newest 5, then Show more for the rest */
/* what of the Mission shows: each visible text block, headings and list items included, and its button */
const missionShown = () => ({shown: [...document.querySelectorAll('.fx-sheet .fx-mission:not([hidden]) > *')].flatMap((e) => e.tagName === 'UL' ? [...e.children] : [e]).map((e) => e.textContent),
  button: document.querySelector('.fx-sheet [data-kind="mission"] .fx-btn')?.textContent ?? null});
const sheet = async (id) => { await page.evaluate((id) => openSheet({kind: 'loop', id}), id); await frames();
  const s = await page.evaluate(() => ({sections: [...document.querySelectorAll('.fx-sheet .fx-sec')].map((b) => b.textContent),
    mission: document.querySelector('.fx-sheet .fx-mission')?.textContent ?? null,
    md: ((m, t) => m && {heads: t(m, 'h4'), items: t(m, 'li'), strong: t(m, 'strong'), code: t(m, 'code'), marks: /\*\*|`|#|\n-/.test(m.textContent)})(
      document.querySelector('.fx-sheet [data-kind="mission"]'), (m, s) => [...m.querySelectorAll(s)].map((e) => e.textContent)),
    win: document.querySelector('.fx-sheet [data-kind="win"] .fx-fact')?.textContent ?? null, winTone: document.querySelector('.fx-sheet [data-kind="win"]')?.dataset.tone ?? null, winLink: document.querySelector('.fx-sheet [data-kind="win"] a')?.href ?? null,
    bubbles: document.querySelectorAll('.fx-sheet .fx-bubble').length, more: document.querySelector('.fx-sheet [data-more]')?.textContent ?? null}));
  return {...s, ...await page.evaluate(missionShown)}; };
const drawerOf = await page.evaluate(() => { const rows = dash.data('loops').data.filter(registered), said = (r) => talkOf(r.loop).filter((e) => e.at).length;
  return {mission: rows.find((r) => r.mission)?.loop, none: rows.find((r) => !r.mission && !r.impact_known)?.loop, missed: rows.find((r) => r.impact_known && !r.impact)?.loop, chatty: rows.sort((a, b) => said(b) - said(a))[0]?.loop}; });
const chat = {};
if (drawerOf.mission) {
  chat.mission = await sheet(drawerOf.mission);
  if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/mission-phone.png'});
  /* scrolled past the Mission, redraws keep the drawer where it is */
  const size = page.viewportSize(); await page.setViewportSize({...size, height: 500}); await frames();
  await page.evaluate(() => { document.querySelector('.fx-sheet').scrollTop = 300; });
  chat.scroll = [];
  for (let i = 0; i < 3; i++) { await page.evaluate(() => dash.draw('sheet')); await frames(); chat.scroll.push(await page.evaluate(() => document.querySelector('.fx-sheet').scrollTop)); }
  await page.setViewportSize(size); await frames();
  const cut = () => page.evaluate(missionShown);
  await page.click('.fx-sheet [data-kind="mission"] .fx-btn'); await frames(); chat.missionOpen = await cut();
  await page.evaluate(() => dash.draw('sheet')); await frames();
  chat.missionKept = await cut();
  await page.click('.fx-sheet [data-kind="mission"] .fx-btn'); await frames(); chat.missionLess = await cut();
  await close();
}
/* a Mission with HTML in it shows it as text: no element but its own paragraph and strong */
const literal = await page.evaluate(() => dash.data('loops').data.find((r) => registered(r) && /</.test(r.mission || ''))?.loop);
if (literal) {
  await page.evaluate((id) => openSheet({kind: 'loop', id}), literal); await frames();
  chat.literal = await page.evaluate(() => ({text: document.querySelector('.fx-sheet .fx-mission').textContent,
    tags: [...document.querySelectorAll('.fx-sheet .fx-mission *')].map((e) => e.tagName), pwned: !!window.pwned,
    button: document.querySelector('.fx-sheet [data-kind="mission"] .fx-btn')?.textContent ?? null}));
  await close();
}
if (drawerOf.none) { chat.none = await sheet(drawerOf.none); await close(); }
if (drawerOf.missed) { chat.missed = await sheet(drawerOf.missed); await close(); }
if (drawerOf.chatty) {
  chat.talk = await sheet(drawerOf.chatty);
  chat.talk.newest = await page.evaluate(() => document.querySelector('.fx-sheet .fx-chat > li:last-child p')?.textContent ?? null);
  if (chat.talk.more) {
    await page.click('.fx-sheet [data-more]'); await frames();
    chat.all = await page.evaluate(() => ({bubbles: document.querySelectorAll('.fx-sheet .fx-bubble').length, more: !!document.querySelector('.fx-sheet [data-more]'),
      newest: document.querySelector('.fx-sheet .fx-chat > li:last-child p')?.textContent ?? null}));
    if (process.env.SHOTS) await page.screenshot({path: process.env.SHOTS + '/conversation-phone.png'});
  }
  await close();
}

/* the Factory graph, at desktop width */
await page.setViewportSize(desk);
ms.factory = await timed(() => page.click('#tab-factory'));
ms.checks = await timed(() => page.click('.fx-ltog[data-layer="check"]'));
const layer = await page.evaluate(() => ({help: document.getElementById('layer-help').textContent, graph: document.getElementById('factory-graph').className}));
/* another project first, so the header's recent chips have two to toggle between */
const other = await page.$$eval('#scope option', (os, s) => os.map((o) => o.value).find((v) => v && v !== s), scope);
if (scope && other) await page.selectOption('#scope', other);
ms.scope = await timed(() => page.selectOption('#scope', scope));
/* on Today, for the scope: the loops doing best in Fleet health, and in Needs you those below their Floor, each its name and its line */
await page.click('#tab-today'); await frames();
const board = await page.evaluate(() => { const card = (b) => [b.querySelector('small').textContent, b.querySelector('span').textContent];
  return {wins: [...document.querySelectorAll('[data-draw="wins"] button')].map(card), far: [...document.querySelectorAll('[data-draw="behind"] button')].map(card),
  behind: [...document.querySelectorAll('#needs [data-behind] .fx-row')].map((b) => [b.querySelector('bdi').textContent, b.querySelector('.t small').textContent])}; });
await page.click('#tab-factory'); await frames();
/* the recent chips: both picks, in name order, the one showing pressed; tapping it goes back to All, tapping it again returns */
const recentChips = () => page.$$eval('.fx-recent button', (bs) => bs.map((b) => b.textContent + (b.getAttribute('aria-pressed') === 'true' ? '*' : '')));
const recent = {before: await recentChips()};
if (recent.before.length) {
  await page.click('.fx-recent button[aria-pressed="true"]'); recent.all = await page.inputValue('#scope');
  await page.click(`.fx-recent button:text-is("${scope}")`); recent.back = await page.inputValue('#scope');
}
const factory = await page.evaluate(() => ({
  count: document.querySelector('[data-draw="factory-count"]').textContent,
  loops: document.querySelectorAll('#factory-graph .fx-fnode[data-tone]').length,
  you: document.querySelectorAll('#factory-graph .fx-fend.you').length,
  nobody: document.querySelectorAll('#factory-graph .fx-fend.nobody').length,
  lines: document.querySelectorAll('#factory-graph .fx-fedges path').length,
  note: !!document.querySelector('#factory-note:not([hidden])'),
  picks: [...document.querySelectorAll('#factory-graph .fx-btn')].map((b) => b.textContent),
}));
Object.assign(factory, layer);
if (factory.picks.length) {
  await page.click('#factory-graph .fx-btn'); await frames();
  factory.picked = await page.evaluate(() => document.querySelectorAll('#factory-graph .fx-fnode[data-tone]').length);
}
if (factory.loops) {
  await page.locator('#factory-graph .fx-fnode[data-tone]').first().click(); await frames();
  factory.drawer = await page.evaluate(() => !!document.querySelector('.fx-sheet h2'));
  await close();
}

/* the graph is a canvas inside its card: scrolling over it moves the graph, not the page; Ctrl-scroll zooms at the pointer;
   lines stay on their chips at any zoom, a redraw included; a drag doesn't click; Fit shows it all; Expand fills the view
   and a loop's drawer opens over it; Escape closes the drawer, then the expanded view */
const canvas = {};
if (await page.locator('#factory-canvas.on').count()) {
  const cv = await page.locator('#factory-canvas').boundingBox(), view = () => page.evaluate(() => ({
    t: document.querySelector('.fx-stage').style.transform, page: document.body.scrollTop, pct: document.querySelector('.fx-cv-pct').textContent,
    sheet: !!document.querySelector('.fx-sheet')}));
  const before = await view();
  await page.mouse.move(cv.x + cv.width / 2, cv.y + cv.height / 2); await page.mouse.wheel(0, 200); await frames();
  const wheeled = await view(); canvas.wheel = wheeled.t !== before.t && wheeled.page === before.page;
  await page.keyboard.down('Control'); await page.mouse.wheel(0, -40); await page.keyboard.up('Control'); await frames();
  canvas.zoom = (await view()).pct;
  await page.evaluate(() => dash.draw('factory')); await frames();
  canvas.onChips = await page.evaluate(() => {
    const chips = [...document.querySelectorAll('#factory-graph .fx-fnode')].map((c) => c.getBoundingClientRect());
    const starts = [...document.querySelectorAll('#factory-graph .fx-fedges path[data-e]')].map((p) => {
      const m = p.getScreenCTM(), q = p.getPointAtLength(0); return {x: m.a * q.x + m.c * q.y + m.e, y: m.b * q.x + m.d * q.y + m.f};
    });
    return starts.length > 0 && starts.every((s) => chips.some((r) => s.x >= r.left - 2 && s.x <= r.right + 2 && s.y >= r.top - 2 && s.y <= r.bottom + 2));
  });
  const chip = await page.locator('#factory-graph .fx-fnode[data-tone]').first().boundingBox();
  await page.mouse.move(chip.x + 10, chip.y + chip.height / 2); await page.mouse.down();
  await page.mouse.move(chip.x + 70, chip.y + 60, {steps: 5}); await page.mouse.up(); await frames();
  const dragged = await view();
  canvas.drag = !dragged.sheet && dragged.t !== before.t;
  /* another tab and back keeps the view; a double click on a loop opens its drawer once */
  const kept = (await view()).t;
  await page.click('#tab-feeds'); await frames(); await page.click('#tab-factory'); await frames();
  canvas.tabKeeps = (await view()).t === kept;
  await page.click('[data-cv="fit"]'); await frames();
  await page.locator('#factory-graph .fx-fnode[data-tone]').first().dblclick(); await frames();
  canvas.once = await page.evaluate(() => !!document.querySelector('.fx-sheet') && !document.querySelector('.fx-sheet .fx-back'));
  await close();
  const fits = () => page.evaluate(() => { const s = document.querySelector('.fx-stage').getBoundingClientRect(), c = document.querySelector('#factory-canvas').getBoundingClientRect();
    return s.left >= c.left - 1 && s.right <= c.right + 1 && s.top >= c.top - 1 && s.bottom <= c.bottom + 1; });
  canvas.fit = await fits();
  await page.mouse.move(cv.x + cv.width / 2, cv.y + cv.height / 2); await page.mouse.wheel(0, 120); await frames();
  const was = (await view()).t;
  await page.click('[data-cv="big"]'); await frames(); await frames();
  canvas.bigFits = await fits();
  const big = await page.locator('#factory-canvas').boundingBox(), size = page.viewportSize();
  canvas.big = big.width >= size.width - 60 && big.height >= size.height - 60;
  /* expanded is modal: what's behind it is inert */
  canvas.bigModal = await page.evaluate(() => document.querySelector('#tabs').closest('[inert]') !== null && !document.querySelector('#factory-canvas').closest('[inert]'));
  await page.locator('#factory-graph .fx-fnode[data-tone]').first().click(); await frames();
  canvas.drawerOver = await page.evaluate(() => { const r = document.querySelector('.fx-sheet')?.getBoundingClientRect();
    return !!r && !!document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)?.closest('.fx-sheet'); });
  await close(); await close();
  canvas.back = (await page.locator('#factory-canvas').boundingBox()).width < size.width - 60 && (await view()).t === was;
}

/* the same Factory on a phone: a list by route, each loop once, under who reads it */
await page.setViewportSize(phone); await frames();
const loops = await page.evaluate(() => ({
  sections: document.querySelectorAll('#factory-graph .fx-route').length,
  rows: document.querySelectorAll('#factory-graph .fx-lrow').length,
  graph: document.querySelectorAll('#factory-graph .fx-fnode').length, canvas: !!document.querySelector('#factory-canvas.on'),
  firstCard: document.querySelectorAll('#factory-graph .fx-route:first-child .fx-lrow').length,
  /* a header's count stays inside the header, however long the name */
  countsVisible: [...document.querySelectorAll('#factory-graph .fx-group small')].every((s) => {
    const r = s.getBoundingClientRect(); return r.width > 0 && r.right <= s.closest('.fx-group').getBoundingClientRect().right + 1;
  }),
  /* a name in a header stays before its count, whatever its script */
  countsAfterNames: [...document.querySelectorAll('#factory-graph .fx-group > span:first-child')].every((s) => {
    const small = s.querySelector('small'), count = document.createRange(); count.setStart(small.firstChild, 0); count.setEnd(small.firstChild, 1);
    return count.getBoundingClientRect().left >= s.querySelector('bdi').getBoundingClientRect().right - 1;
  }),
}));
loops.firstCardAll = await page.locator('#factory-graph .fx-route:first-child .fx-all button').click({timeout: 1000})
  .then(() => page.evaluate(() => document.querySelectorAll('#factory-graph .fx-route:first-child .fx-lrow').length), () => null);
const drawer = async (name) => {
  const row = page.locator(`#factory-graph .fx-lrow[data-loop="${name}"]`);
  if (!await row.count()) return null;
  await row.first().click(); await frames();
  const out = {p: await sheetText(), changes: await page.evaluate(() => document.querySelectorAll('.fx-sheet .fx-changes li').length),
    groups: await page.evaluate(() => [...document.querySelectorAll('.fx-sheet .fx-changes')].map((ul) => ul.previousElementSibling?.textContent)),
    title: await page.evaluate(() => ({h2: document.querySelector('.fx-sheet h2')?.textContent, at: document.querySelector('.fx-sheet h2 .fx-id')?.textContent ?? null,
      hover: document.querySelector('.fx-sheet h2 .fx-id')?.title ?? null, stands: document.querySelector('.fx-sheet .fx-stands')?.textContent ?? null})),
    onePct: await page.evaluate(() => { const p = [...document.querySelectorAll('.fx-sheet .fx-fact')].find((f) => f.textContent.startsWith('1%: '));
      return p ? {line: p.textContent, rubbed: !!window.rubbed, tags: [...p.querySelectorAll('span *')].map((e) => e.tagName)} : null; }),
    moved: await page.evaluate(() => [...document.querySelectorAll('.fx-sheet .fx-moved')].flatMap((m) => [m.parentNode.querySelector('a, span:not(.fx-dot)').textContent, m.textContent]))};
  if (process.env.SHOTS && name === 'shop1') await page.screenshot({path: process.env.SHOTS + '/loop-changes.png'});
  await close(); return out;
};
const shop1 = await drawer('shop1'), lonely = await drawer('lonely');
if (shop1) { loops.onePct = shop1.onePct; loops.compound = shop1.p.find((s) => / confirmed since /.test(s)); loops.moved = shop1.moved; }
if (lonely) loops.lonelyChanges = lonely.onePct;
if (shop1) { loops.changes = shop1.changes; loops.groups = shop1.groups; loops.good = shop1.p.find((s) => s.startsWith('Good: ')); loops.read = shop1.p.find((s) => s.includes('may change it')); }
if (lonely) loops.measured = lonely.p.find((s) => s.startsWith('Good: '));
const nobody = await drawer('nobody');
const opsA = await drawer('ops-a');
/* a handle shows only in its loop's drawer, as an acronym after the name with what it stands for; the row and the page outside the drawer use the name */
if (opsA) loops.handle = {...opsA.title, row: await page.textContent('#factory-graph .fx-lrow[data-loop="ops-a"] bdi'),
  elsewhere: await page.evaluate(() => /\bASK\b|Answers Seekers Kindly/.test(document.querySelector('main, body').innerText))};
if (opsA) loops.met = opsA.p.filter((s) => s.startsWith('Met Target'));
if (opsA) loops.next = opsA.p.find((s) => s.startsWith('Next check'));
if (opsA) loops.aim = ['Floor safe', 'Its supervisor', 'Good: '].map((t) => opsA.p.find((s) => s.startsWith(t)));
if (nobody) { loops.offPct = nobody.onePct?.line; loops.offChanges = nobody.changes; }
if (nobody) { loops.offGood = nobody.p.find((s) => s.startsWith('Good: ')); loops.offOwner = nobody.p.find((s) => s.startsWith('Needs you')); }

/* Fleet health and the Improver, folded under the loops on Today */
await page.click('#tab-today'); await frames();
await page.evaluate(() => document.querySelectorAll('.fx-disc details').forEach((d) => { d.open = true; })); await frames();
const evals = await page.evaluate(() => ({rows: Object.fromEntries([...document.querySelectorAll('#evals .fx-eval')].map((li) => [li.firstChild.textContent, li.lastChild.textContent])),
  below: document.querySelectorAll('#evals .fx-row').length}));
if (process.env.SHOTS) await page.locator('#evals').screenshot({path: process.env.SHOTS + '/evaluations.png'});
const improver = {scope, hidden: await page.locator('#improver').isHidden(), rows: await page.locator('#improver .fx-row').count(), rate: await page.textContent('[data-draw="improver-rate"]')};
if (improver.rows) {
  await page.locator('#improver .fx-row').first().click(); await frames();
  improver.detail = await page.evaluate(() => /Why: .*Target: lacks: Published.*Window: 1 run.*Read on: /s.test(document.querySelector('#improver .fx-more:not([hidden])')?.textContent || ''));
  if (process.env.SHOTS) await page.locator('#improver').screenshot({path: process.env.SHOTS + '/improver.png'});
}
ms.overflow = await page.evaluate(() => document.body.scrollWidth - document.body.clientWidth);
await browser.close();
console.log(JSON.stringify({board, recent, every: everyBad, everyCount, ms, errors, attention, back, factory, canvas, loops, improver, form, talk, chat, evals, waiting, acts, look, notes}));
