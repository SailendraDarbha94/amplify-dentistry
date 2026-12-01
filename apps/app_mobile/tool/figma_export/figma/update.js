// Refreshes some screens of a board that already exists, without rebuilding
// it: AMP.update(['today', 'dantai_home']). A screen the board has is
// replaced where it stands; one it lacks is added at the end of its section.
// The flow map is drawn again, links that pointed at a replaced screen are
// moved to the new one, and the screenshots page gets the new pictures.
//
// Unlike AMP.run it changes nothing else: variables, text styles and the
// design system page are read, never reset, and no other screen is touched.
(() => {
  const A = window.AMP;
  const NS = 'ampdent';
  const TEAL = { r: 0.0, g: 0.41, b: 0.45 };
  const GREY = { r: 0.42, g: 0.47, b: 0.48 };
  const STEP = 360 + A.GAP;
  const sectionName = (s) => s.replace(/^\d+\s+/, '');
  const frameName = (e) => (e.route ? `${e.title}  ·  ${e.route}` : e.title);
  const go = (to) => [{ trigger: { type: 'ON_CLICK' }, actions: [{ type: 'NODE', destinationId: to, navigation: 'NAVIGATE', transition: null, preserveScrollPosition: false }] }];
  const back = [{ trigger: { type: 'ON_CLICK' }, actions: [{ type: 'BACK' }] }];
  const isScreen = (n) => n.type === 'FRAME' && !!n.getSharedPluginData(NS, 'screen');

  // Points lib.js at what the board already has: its pages, its colour
  // variables and text styles (by name, values left as they are), its icon
  // components and its screens.
  A.attach = async () => {
    for (const name of Object.values(A.PAGE_NAMES)) {
      if (!figma.root.children.some((p) => p.name === name)) throw new Error(`This file has no page "${name}": it holds no board to update. Build one with AMP.run().`);
    }
    await A.setupPages();
    const t = (A.tokens = await A.getJson('/tokens.json'));
    const cols = await figma.variables.getLocalVariableCollectionsAsync();
    const vars = await figma.variables.getLocalVariablesAsync();
    A.vars = { light: new Map(), dark: new Map() };
    for (const mode of ['light', 'dark']) {
      const col = cols.find((c) => c.name === (mode === 'light' ? 'Colour · Light' : 'Colour · Dark'));
      if (!col) continue;
      const order = [
        ...Object.entries(t[mode].scheme).map(([k, v]) => ['scheme/' + k, v]),
        ...Object.entries(t[mode].semantic).map(([k, v]) => ['semantic/' + k, v]),
      ];
      for (const [name, hex] of order) {
        const v = vars.find((e) => e.name === name && e.variableCollectionId === col.id);
        if (v && !A.vars[mode].has(hex.toLowerCase())) A.vars[mode].set(hex.toLowerCase(), v);
      }
    }
    const styles = await figma.getLocalTextStylesAsync();
    A.textStyles = [];
    for (const [name, s] of Object.entries(t.light.text)) {
      const st = s.size && styles.find((x) => x.name === 'Type/' + name);
      if (st) A.textStyles.push({ id: st.id, name, size: s.size, weight: s.weight || 400, lh: s.height || null, ls: s.spacing || 0 });
    }
    for (const w of [300, 400, 500, 600, 700]) await A.loadFont(A.fontOf(w));
    await A.loadFont(A.fontOf(400, true));

    // Icons live in the design system's grid; a new one waits in a holder
    // until it is given a cell there.
    A.icons = { glyphs: (await A.getJson('/icon_glyphs.json')).glyphs, names: await A.getJson('/icon_names.json') };
    A.iconComps = new Map();
    await figma.setCurrentPageAsync(A.pages.ds);
    for (const c of A.pages.ds.findAll((n) => n.type === 'COMPONENT' && !!n.getSharedPluginData(NS, 'cp'))) {
      A.iconComps.set(Number(c.getSharedPluginData(NS, 'cp')), c);
    }
    const known = A.iconComps.size;
    const holder = figma.createFrame();
    A.pages.ds.appendChild(holder);
    holder.name = 'Icons used';
    holder.x = -400; holder.y = -400;
    A.iconHolder = holder;

    A.manifest = await A.getJson('/manifest.json');
    const page = A.pages.screens;
    await figma.setCurrentPageAsync(page);
    A.screens = {};
    A.sections = {};
    for (const sec of page.children) {
      if (sec.type !== 'SECTION') continue;
      for (const f of sec.children) if (isScreen(f)) A.screens[f.getSharedPluginData(NS, 'screen')] = f.id;
    }
    for (const e of A.manifest) {
      const sec = page.children.find((c) => c.type === 'SECTION' && c.name === sectionName(e.section));
      if (sec) A.sections[e.section] = sec.id;
    }
    return { screens: Object.keys(A.screens).length, icons: known, variables: A.vars.light.size + A.vars.dark.size, textStyles: A.textStyles.length };
  };

  // Gives each icon made during the update a cell in the design system's
  // grid, as the build does, and corrects the count in its heading.
  const fileNewIcons = async () => {
    const holder = A.iconHolder;
    const fresh = [...holder.children];
    const grid = A.pages.ds.findOne((n) => n.type === 'FRAME' && n.name === 'Icon grid');
    if (fresh.length && !grid) return fresh.length; // left in "Icons used"
    for (const c of fresh) {
      const cell = figma.createFrame();
      grid.appendChild(cell);
      cell.name = c.name;
      cell.layoutMode = 'VERTICAL';
      cell.itemSpacing = 8;
      cell.paddingLeft = cell.paddingRight = cell.paddingTop = cell.paddingBottom = 12;
      cell.resize(124, 80);
      cell.primaryAxisSizingMode = 'AUTO';
      cell.counterAxisSizingMode = 'FIXED';
      cell.counterAxisAlignItems = 'CENTER';
      cell.fills = [];
      cell.appendChild(c);
      const lab = await A.text(cell, c.name.replace('Icon/', ''), 10, 400, GREY);
      lab.textAlignHorizontal = 'CENTER';
      lab.resize(100, lab.height); lab.textAutoResize = 'HEIGHT';
    }
    holder.remove();
    if (fresh.length) {
      const head = A.pages.ds.findOne((n) => n.type === 'TEXT' && /^Icons in use \(\d+\)/.test(n.characters));
      if (head) {
        for (const f of head.getRangeAllFontNames(0, head.characters.length)) await figma.loadFontAsync(f);
        head.characters = head.characters.replace(/\(\d+\)/, `(${A.iconComps.size})`);
      }
    }
    return fresh.length;
  };

  // Where A.arrange would put the sections as they are now; null when the
  // board was laid out differently (someone moved a section by hand).
  const arrangedLikeBuild = (page) => {
    const order = ['Flow map', 'First run', 'Today', 'Patients', 'Chart', 'Notes and Rx', 'Plan and consent', 'Billing', 'Schedule', 'More', 'Settings', 'Dark theme'];
    const secs = order.map((n) => page.children.find((c) => c.type === 'SECTION' && c.name === n)).filter(Boolean);
    let x = 0, y = 0, rowH = 0;
    for (const sec of secs) {
      if (x > 0 && x + sec.width > 9600) { x = 0; y += rowH + 320; rowH = 0; }
      if (Math.abs(sec.x - x) > 1 || Math.abs(sec.y - y) > 1) return false;
      x += sec.width + 320;
      rowH = Math.max(rowH, sec.height);
    }
    return true;
  };

  // Moves every link, and the play button's starting points, from the
  // frames in [moved] (old id -> new id) to their replacements.
  const repoint = async (page, moved) => {
    let n = 0;
    for (const node of page.findAll((x) => 'reactions' in x && x.reactions && x.reactions.length > 0)) {
      if (moved.has(node.id)) continue;
      const next = JSON.parse(JSON.stringify(node.reactions));
      let changed = false;
      for (const r of next) {
        for (const a of [...(r.actions || []), ...(r.action ? [r.action] : [])]) {
          if (a && moved.has(a.destinationId)) { a.destinationId = moved.get(a.destinationId); changed = true; }
        }
        if (r.actions) delete r.action;
      }
      if (!changed) continue;
      try { await node.setReactionsAsync(next); n++; } catch (e) { /* a link into its own frame: dropped with the old frame */ }
    }
    try {
      page.flowStartingPoints = page.flowStartingPoints.map((s) => (moved.has(s.nodeId) ? { nodeId: moved.get(s.nodeId), name: s.name } : s));
    } catch (e) {}
    return n;
  };

  // The taps of the screens in [ids], and of any screen onto one in
  // [added]: what buildPrototype sets, for these screens only.
  const link = async (ids, added, out) => {
    const nodeOf = async (id) => (A.screens[id] ? figma.getNodeByIdAsync(A.screens[id]) : null);
    const mine = new Set(ids), fresh = new Set(added);
    for (const [from, to, , how] of A.EDGES) {
      if (!how || !A.screens[from] || !A.screens[to]) continue;
      if (!mine.has(from) && !fresh.has(to)) continue;
      const f = await nodeOf(from);
      let node = null;
      if (how.key) node = f.findOne((n) => n.getSharedPluginData(NS, 'key') === how.key);
      else if (how.icon) { node = f.findOne((n) => n.type === 'INSTANCE' && n.name === how.icon); if (node && node.parent.type === 'FRAME' && node.parent !== f) node = node.parent; }
      else if (how.text) node = f.findOne((n) => n.type === 'TEXT' && n.characters === how.text);
      if (!node) { out.missed.push(from + '>' + to); continue; }
      try { await node.setReactionsAsync(go(A.screens[to])); out.links++; } catch (e) { out.missed.push(from + '>' + to + ' ' + String(e).slice(0, 60)); }
    }
    const tabs = ['today', 'patients', 'schedule', 'more'].map((t) => A.screens[t]);
    for (const id of ids) {
      const e = A.manifest.find((m) => m.id === id);
      const f = await nodeOf(id);
      if (!f) continue;
      const dests = f.findAll((n) => n.getSharedPluginData(NS, 'widget') === 'NavigationDestination').sort((a, b) => a.absoluteTransform[0][2] - b.absoluteTransform[0][2]);
      if (dests.length === 4 && !e.section.startsWith('11')) {
        for (let i = 0; i < 4; i++) {
          if (!tabs[i] || tabs[i] === f.id) continue;
          try { await dests[i].setReactionsAsync(go(tabs[i])); out.links++; } catch (err) { out.missed.push('tab ' + id + ' ' + i); }
        }
      }
      const backs = f.findAll((n) => (n.type === 'INSTANCE' && (n.name === 'Icon/arrow_back' || n.name === 'Icon/close')) || n.getSharedPluginData(NS, 'key') === 'tooth-sheet-close');
      for (const b of backs) {
        const target = b.type === 'INSTANCE' && b.parent.type === 'FRAME' && b.parent !== f ? b.parent : b;
        try { await target.setReactionsAsync(back); out.links++; } catch (err) {}
      }
    }
  };

  // An arrow for each tap between two screens of one section that has
  // none yet. Screens are taken where they stand; a new arrow goes in the
  // next free lane above them, so it never lies on an old one.
  const sectionArrows = async (ids) => {
    const mine = new Set(ids);
    let n = 0;
    for (const [name, list] of A.layout(A.manifest)) {
      if (!list.some((e) => mine.has(e.id))) continue;
      const sec = await figma.getNodeByIdAsync(A.sections[name]);
      if (!sec) continue;
      const frames = {};
      for (const f of sec.children) if (isScreen(f)) frames[f.getSharedPluginData(NS, 'screen')] = f;
      const drawn = new Set(sec.children.filter((c) => c.type === 'VECTOR' && c.name.includes(' > ')).map((c) => c.name));
      let lane = sec.children.filter((c) => c.type === 'VECTOR' && c.name.includes(' > ') && c.y < A.TOP - 30).length;
      for (const [from, to, label] of A.EDGES) {
        const a = frames[from], b = frames[to];
        if (!a || !b || drawn.has(`${from} > ${to}`) || !(mine.has(from) || mine.has(to))) continue;
        const reverse = drawn.has(`${to} > ${from}`);
        drawn.add(`${from} > ${to}`);
        if (Math.abs(b.x - a.x - STEP) < 1 && !reverse) {
          const y = A.TOP + 380;
          await A.arrow(sec, [[a.x + 360 + 10, y], [b.x - 12, y]], { name: `${from} > ${to}` });
          const t = await A.text(sec, label, 12, 600, TEAL);
          t.textAlignHorizontal = 'CENTER';
          t.resize(A.GAP - 16, t.height); t.textAutoResize = 'HEIGHT';
          t.x = a.x + 360 + 8; t.y = y - 12 - t.height;
        } else {
          const y = A.TOP - 54 - (lane % 7) * 22;
          lane++;
          const right = b.x > a.x;
          const x1 = a.x + 180 + (right ? 40 : -40) + (lane % 3) * 8, x2 = b.x + 180 + (right ? -40 : 40) - (lane % 3) * 8;
          await A.arrow(sec, [[x1, A.TOP - 30], [x1, y], [x2, y], [x2, A.TOP - 30]], { name: `${from} > ${to}`, weight: 1.5, dashed: reverse });
          const t = await A.text(sec, label, 11, 600, TEAL);
          const bg = figma.createRectangle();
          sec.appendChild(bg);
          sec.appendChild(t);
          t.x = (x1 + x2) / 2 - t.width / 2; t.y = y - t.height / 2;
          bg.x = t.x - 5; bg.y = t.y - 1; bg.resize(t.width + 10, t.height + 2);
          bg.fills = sec.fills && sec.fills.length ? sec.fills.map((f) => ({ ...f, opacity: 1 })) : [{ type: 'SOLID', color: { r: 1, g: 1, b: 1 } }];
          bg.name = 'Label backing';
        }
        n++;
      }
    }
    return n;
  };

  // The pictures of [ids] on the screenshots page: a changed screen gets
  // its new picture in place, a new one joins the end of its section's row,
  // and the rows below move down if the row grew.
  const pictures = async (ids) => {
    const page = A.pages.built;
    await figma.setCurrentPageAsync(page);
    const byName = (e) => page.children.find((c) => c.type === 'FRAME' && c.name === frameName(e));
    let n = 0;
    for (const id of ids) {
      const e = A.manifest.find((m) => m.id === id);
      const row = A.manifest.filter((m) => m.section === e.section && m.id !== id).map(byName).filter(Boolean);
      const fill = [{ type: 'IMAGE', imageHash: await A.image('/screens/' + e.file), scaleMode: 'FILL' }];
      let f = byName(e);
      const top = f ? f.y : row.length ? row[0].y : null;
      if (top === null) continue;
      const bottomBefore = Math.max(...[...row, ...(f ? [f] : [])].map((c) => c.y + c.height));
      if (!f) {
        f = figma.createFrame();
        page.appendChild(f);
        f.name = frameName(e);
        f.x = Math.max(...row.map((c) => c.x)) + 420;
        f.y = top;
      }
      f.resize(360, e.h);
      f.fills = fill;
      const grew = Math.max(bottomBefore, f.y + f.height) - bottomBefore;
      if (grew > 0) for (const c of page.children) if (c.y >= bottomBefore) c.y += grew;
      n++;
    }
    return n;
  };

  A.update = async (ids) => {
    if (!Array.isArray(ids) || !ids.length) throw new Error("Name the screens to refresh: AMP.update(['today', 'dantai_home']).");
    try {
      return await update(ids);
    } finally {
      // The holder for new icons is a scratch frame: never left behind empty.
      const holder = A.iconHolder;
      if (holder && !holder.removed && holder.children.length === 0) holder.remove();
    }
  };

  const update = async (ids) => {
    const out = { board: await A.attach(), replaced: [], added: [], links: 0, missed: [] };
    const page = A.pages.screens;
    const unknown = ids.filter((id) => !A.manifest.some((e) => e.id === id));
    if (unknown.length) throw new Error('Not in this export: ' + unknown.join(', '));
    const tidy = arrangedLikeBuild(page);
    A.progress = { done: 0, total: ids.length, errors: [], stage: 'update' };

    const moved = new Map();
    for (const id of ids) {
      const e = A.manifest.find((m) => m.id === id);
      const sec = A.sections[e.section] ? await figma.getNodeByIdAsync(A.sections[e.section]) : null;
      if (!sec) { out.missed.push(`${id}: the board has no section "${sectionName(e.section)}"`); continue; }
      const old = A.screens[id] ? await figma.getNodeByIdAsync(A.screens[id]) : null;
      // A new screen goes after the last one standing; a frame about to be
      // replaced is not one of them, its replacement is.
      const standing = sec.children.filter((c) => isScreen(c) && !moved.has(c.id));
      const x = old ? old.x : standing.length ? Math.max(...standing.map((c) => c.x)) + STEP : A.PAD;
      const f = await A.buildScreen(e, sec, x, old ? old.y : A.TOP);
      const w = Math.max(sec.width, f.x + 360 + A.PAD), h = Math.max(sec.height, f.y + f.height + A.PAD);
      if (w > sec.width || h > sec.height) sec.resizeWithoutConstraints(w, h);
      if (old) { moved.set(old.id, f.id); out.replaced.push(id); } else out.added.push(id);
      A.progress.done++;
    }
    const done = [...out.replaced, ...out.added];
    out.repointed = await repoint(page, moved);
    for (const oldId of moved.keys()) (await figma.getNodeByIdAsync(oldId)).remove();
    await link(done, out.added, out);
    out.arrows = await sectionArrows(out.added);

    // The map is drawn afresh beside the old one, which goes only once the
    // new one stands.
    const oldMap = page.children.find((c) => c.type === 'SECTION' && c.name === 'Flow map');
    const at = oldMap ? { x: oldMap.x, y: oldMap.y } : { x: 0, y: 0 };
    out.map = await A.buildFlowMap(at.x, at.y - 200000);
    const map = await figma.getNodeByIdAsync(A.flowMapId);
    if (oldMap) oldMap.remove();
    map.x = at.x; map.y = at.y;
    if (tidy) A.arrange();
    else out.layout = 'The sections were not where the build puts them, so none was moved: check for overlaps beside the widened ones.';

    out.newIcons = await fileNewIcons();
    out.pictures = await pictures(done);
    await figma.setCurrentPageAsync(page);
    const shown = [];
    for (const id of done) shown.push(await figma.getNodeByIdAsync(A.screens[id]));
    figma.currentPage.selection = shown;
    figma.viewport.scrollAndZoomIntoView(shown);
    out.problems = A.progress.errors;
    return out;
  };
})();
'update loaded';
