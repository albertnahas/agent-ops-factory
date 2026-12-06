/* Local stand-in for the claude.ai dashboard runtime, so dashboard/index.html runs unchanged as a plain file.
   It provides the part of `dash` the page uses (data, calc, onData, draw, params, setLink, colors) and the design tokens,
   built from fleet/dashboard/look.json; filters start at fleet/dashboard/params.json. Only when the data carries a `store`
   (a test's, {actions: {id: row}, applied: {id: row}}) does it also stand in for `claude.use('db')` and `'user'`, so the
   saved-rows datasets and the page's writes run offline; a plain local page has no store, so it offers no actions. fleet/fleet.py inlines this, the data (window.FLEET) and the page into dashboard.html. */
(() => {
  const {look} = window.FLEET;
  let params = {...window.FLEET.params};
  const tokens = (t) => `--color-bg:${t.ground};--color-fg:${t.text};--color-fg-muted:${t.muted};--color-border-line:${t.border};
    --color-panel:${t.card};--color-ok:${t.good};--color-warn:${t.warning};--color-bad:${t.bad};
    --cds-chart-grid:color-mix(in srgb, ${t.text} 12%, ${t.card});`;
  const css = document.createElement('style');
  css.textContent = `
    :root { ${tokens(look.light)} --cds-radius:${look.corners}; --cds-gap-sm:8px; --cds-gap-md:16px; --cds-font-weight-medium:500;
      --cds-font-size-caption:${look.sizes.caption}; --cds-font-size-body:${look.sizes.body}; --cds-font-size-heading:${look.sizes.heading};
      --cds-font-size-title:${look.sizes.title}; --font-anthropic-sans:${look.fonts.text}; --font-anthropic-serif:${look.fonts.display}; color-scheme: light dark; }
    @media (prefers-color-scheme: dark) { :root { ${tokens(look.dark)} } }
    /* as on claude.ai: --color-bg is the page's ground and --color-panel its cards; the page scrolls inside an element, not the document */
    html { height: 100%; overflow: hidden; } body { height: 100%; overflow-y: auto; margin: 0; background: var(--color-bg); }
    #dash-root { max-width: 1200px; margin: 0 auto; padding: 24px 16px 48px; }
    .dash-select { font: inherit; font-size: var(--cds-font-size-caption); color: var(--color-fg); background: var(--color-panel);
      border: 1px solid var(--color-border-line); border-radius: 6px; padding: 5px 8px; }`;
  document.head.append(css);

  const datasets = {}, calcs = {}, draws = {}, widths = new WeakMap();
  /* as on claude.ai, a drawing runs again when its element's width changes, opening a hidden tab included */
  const resized = new ResizeObserver((entries) => requestAnimationFrame(() => entries.forEach(({target: e}) => {
    if (!e.closest('[hidden]') && widths.get(e) !== e.clientWidth) { widths.set(e, e.clientWidth); run(e.dataset.draw, e); }
  })));
  for (const id of ['loops', 'waiting', 'changes', 'questions', 'talk', 'costs', 'code']) {
    const d = window.FLEET[id];
    /* as on claude.ai, a cell is a string, number, boolean or null */
    d.rows.forEach((r) => Object.entries(r).forEach(([k, v]) => { if (v !== null && typeof v === 'object') throw new TypeError(`${id}.${k} is not a scalar: ${JSON.stringify(v)}`); }));
    datasets[id] = {status: 'ok', data: d.rows, meta: d.meta, columns: Object.keys(d.rows[0] || {})};
  }
  /* saved rows, as claude.ai reads a store collection: a row per document with its name as id. A write lands in the
     dataset a moment after it resolves, as the real store's may, so a test proves the page doesn't wait for it */
  const store = window.FLEET.store, paths = {'data/fleet/actions': 'actions', 'data/fleet/applied': 'applied'};
  const saved = (id) => { datasets[id] = {status: 'ok', data: Object.entries(store[id]).map(([k, v]) => ({id: k, ...v})), columns: ['id']}; };
  if (store) {
    Object.values(paths).forEach(saved);
    const doc = (path) => { const at = path.lastIndexOf('/'), id = paths[path.slice(0, at)], name = path.slice(at + 1);
      const land = (f) => new Promise((ok) => { f(); setTimeout(() => { saved(id); rerun(); }, 100); ok(); });
      return {id: name, set: (row) => land(() => { store[id][name] = {...row}; }), delete: () => land(() => { delete store[id][name]; })}; };
    let n = 0;
    const db = {doc, collection: (path) => ({doc: (id) => doc(path + '/' + (id || 'a' + ++n))})};
    window.claude = {use: async (name) => ({db, user: {canEdit: async () => !store.readonly}})[name] || null};
  }
  /* as on claude.ai, the first drawings run before the data has come: every dataset says loading, then the data lands */
  let loaded = false;
  setTimeout(() => { loaded = true; rerun(); }, 50);
  /* as claude.ai's check, a drawing writes only inside its own element; what shows elsewhere is set in onData */
  const run = (name, e) => {
    const seen = new MutationObserver(() => {});
    seen.observe(document.documentElement, {subtree: true, childList: true, attributes: true, characterData: true});
    try { draws[name](e); } finally {
      for (const r of seen.takeRecords()) if (!e.contains(r.target)) console.error(`drawing "${name}" wrote outside itself: ${r.type} ${r.attributeName || ''} on ${r.target.id || r.target.nodeName}`);
      seen.disconnect();
    }
  };
  /* as claude.ai's check, outside a drawing a script sets only these attributes, a drawing's own element only hidden, and
     never anything inside a drawing */
  const FREE = ['class', 'style', 'hidden', 'open', 'disabled', 'checked', 'selected', 'value', 'tabindex'];
  const stray = (r) => { const e = r.target.nodeType === 1 ? r.target : r.target.parentElement, d = e && e.closest('[data-draw]');
    return r.type !== 'attributes' || (d ? d !== e || r.attributeName !== 'hidden' : !FREE.includes(r.attributeName) && !r.attributeName.startsWith('aria-')); };
  const watch = (fn) => {
    const seen = new MutationObserver(() => {});
    seen.observe(document.documentElement, {subtree: true, childList: true, attributes: true, characterData: true});
    try { fn(); } finally {
      for (const r of seen.takeRecords()) if (stray(r)) { const e = r.target.nodeType === 1 ? r.target : r.target.parentElement;
        console.error(`onData wrote outside a drawing: ${r.type} ${r.attributeName || ''} on ${e ? e.id || e.closest('[data-draw]')?.dataset.draw || e.nodeName : 'a removed node'}`); }
      seen.disconnect();
    }
  };
  const watchers = [];
  const rerun = () => { Object.values(calcs).forEach((c) => delete c.value); watchers.forEach(watch); Object.keys(draws).forEach((n) => window.dash.draw(n)); };
  const dark = matchMedia('(prefers-color-scheme: dark)');
  window.dash = {
    get colors() { return (dark.matches ? look.dark : look.light).charts; },
    data(id) {
      if (!loaded) return {status: 'loading', data: null};
      if (datasets[id]) return datasets[id];
      const c = calcs[id];
      if (!c) return {status: 'missing', data: null};
      if (!('value' in c)) c.value = c.fn(...c.inputs.map((i) => this.data(i).data));
      return {status: 'ok', data: c.value};
    },
    calc(id, spec) { calcs[id] = {...spec}; },
    onData(fn) { watchers.push(fn); watch(fn); },
    draw(name, fn) {
      if (fn) draws[name] = fn;
      /* as on claude.ai, an element under a hidden attribute (its own, or a hidden tab's) is drawn once that's lifted */
      document.querySelectorAll(`[data-draw="${name}"]`).forEach((e) => {
        if (!draws[name]) return;
        resized.observe(e); if (e.closest('[hidden]')) return;
        run(name, e); widths.set(e, e.clientWidth);
      });
    },
    params() { return {...params}; },
    setParams(v) { params = {...params, ...v}; rerun(); },
    resetParams() { params = {...window.FLEET.params}; rerun(); },
    setLink(name) { history.replaceState(null, '', name ? '#' + name : location.pathname); },
  };
  dark.addEventListener('change', () => location.reload());
  /* a local page only: who runs now, from the build's running.js (by its full path, so a copy of the page reads it too),
     which `fleet.py --running` rewrites between builds. A
     file:// page can't fetch, so it loads as a script every POLL ms. While it is under FRESH ms old it is the whole truth
     about who runs, so a run that ended leaves at once; an older one (nothing rewrites it) gives way to what the build
     saw. Every poll takes its times, and the page redraws only when which loops run changes (a run with no usual length,
     or past it, gets a later trust each time, which alone is no reason to redraw) */
  const POLL = 10000, FRESH = 120000, KEYS = ['running_since', 'running_until', 'usual_secs'];
  const loops = window.FLEET.loops.rows, built = new Map(loops.map((r) => [r, KEYS.map((k) => r[k] ?? null)]));
  const who = (vals) => JSON.stringify(vals.map((v) => v[0] !== null));
  let shown = who([...built.values()]);
  const live = () => {
    const s = document.createElement('script');
    s.src = window.FLEET.running + '?' + Date.now();
    s.onload = s.onerror = () => {
      s.remove();
      const f = window.FLEET_RUNNING, fresh = f && Date.now() - Date.parse(f.at) < FRESH;
      const now = loops.map((r) => fresh ? KEYS.map((k, i) => f.rows[r.loop] ? f.rows[r.loop][k] ?? null : i < 2 ? null : r.usual_secs ?? null) : built.get(r));
      loops.forEach((r, i) => KEYS.forEach((k, j) => { r[k] = now[i][j]; }));
      const seen = who(now);
      if (seen !== shown) { shown = seen; rerun(); }
    };
    document.head.append(s);
  };
  setInterval(live, POLL); live();
})();
