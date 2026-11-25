// Rebuilds the exported screens as Figma layers: each screen's layer tree
// becomes frames, shapes, text and icon instances (setup.js makes the
// variables, text styles and icon components they point at).
// Loaded by build.js into the Figma page, where the plugin API is the
// global `figma`.
(() => {
  const A = (window.AMP = window.AMP || {});
  const BASE = A.base || 'http://127.0.0.1:8765';
  A.progress = { done: 0, total: 0, errors: [], stage: 'idle' };
  const NS = 'ampdent';

  const getJson = async (p) => (await fetch(BASE + p, { cache: 'no-store' })).json();
  const getBytes = async (p) =>
    new Uint8Array(await (await fetch(BASE + p, { cache: 'no-store' })).arrayBuffer());

  // Figma takes no image over 4096 px a side, and a long page at 2x is
  // taller than that: such a picture is scaled down here first.
  const MAX_IMAGE = 4096;
  const images = new Map();
  A.image = async (p) => {
    if (images.has(p)) return images.get(p);
    let bytes = await getBytes(p);
    const view = new DataView(bytes.buffer);
    const w = view.getUint32(16), h = view.getUint32(20); // PNG header
    if (Math.max(w, h) > MAX_IMAGE) {
      const k = MAX_IMAGE / Math.max(w, h);
      const bitmap = await createImageBitmap(new Blob([bytes], { type: 'image/png' }));
      const canvas = new OffscreenCanvas(Math.floor(w * k), Math.floor(h * k));
      canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      bytes = new Uint8Array(await (await canvas.convertToBlob({ type: 'image/png' })).arrayBuffer());
    }
    const hash = figma.createImage(bytes).hash;
    images.set(p, hash);
    return hash;
  };
  const rgb = (h) => ({
    r: parseInt(h.slice(1, 3), 16) / 255,
    g: parseInt(h.slice(3, 5), 16) / 255,
    b: parseInt(h.slice(5, 7), 16) / 255,
  });
  const alphaOf = (h) => (h.length >= 9 ? parseInt(h.slice(7, 9), 16) / 255 : 1);
  const WEIGHT = { 100: 'Thin', 200: 'ExtraLight', 300: 'Light', 400: 'Regular', 500: 'Medium', 600: 'SemiBold', 700: 'Bold', 800: 'ExtraBold', 900: 'Black' };
  const fontOf = (w, italic) => {
    const base = WEIGHT[w] || 'Regular';
    return { family: 'Roboto', style: italic ? (base === 'Regular' ? 'Italic' : base + ' Italic') : base };
  };
  const loaded = new Set();
  const loadFont = async (f) => {
    const k = f.family + '/' + f.style;
    if (loaded.has(k)) return;
    await figma.loadFontAsync(f);
    loaded.add(k);
  };
  A.loadFont = loadFont;
  A.rgb = rgb;
  A.fontOf = fontOf;
  A.getJson = getJson;

  // ------------------------------------------------------------- paints
  A.paint = (hex, dark) => {
    let p = { type: 'SOLID', color: rgb(hex), opacity: Math.round(alphaOf(hex) * 1000) / 1000 };
    const v = A.vars && A.vars[dark ? 'dark' : 'light'].get(hex.slice(0, 7).toLowerCase());
    // A bound colour takes the variable's own alpha, so a see-through tint
    // (a 12% state layer, a disabled fill) keeps its raw colour instead.
    if (v && p.opacity >= 0.999) p = figma.variables.setBoundVariableForPaint(p, 'color', v);
    return [p];
  };

  // ------------------------------------------------------------- layers
  const elevEffects = (e) => {
    const lvl = e <= 1 ? 0 : e <= 3 ? 1 : 2;
    const sh = (a, y, radius, spread) => ({ type: 'DROP_SHADOW', color: { r: 0, g: 0, b: 0, a }, offset: { x: 0, y }, radius, spread, visible: true, blendMode: 'NORMAL' });
    return [sh(0.3, [1, 1, 2][lvl], [2, 3, 3][lvl], 0), sh(0.15, [1, 4, 6][lvl], [3, 8, 10][lvl], [1, 3, 4][lvl])];
  };

  const applyShape = (node, n, dark) => {
    const maxR = Math.min(n.w, n.h) / 2;
    if (n.ellipse && node.type !== 'ELLIPSE') node.cornerRadius = maxR;
    if (n.r && node.type !== 'ELLIPSE') {
      const r = n.r.map((v) => Math.min(v, maxR));
      if (r.every((v) => v === r[0])) node.cornerRadius = r[0];
      else { node.topLeftRadius = r[0]; node.topRightRadius = r[1]; node.bottomRightRadius = r[2]; node.bottomLeftRadius = r[3]; }
    }
    if (n.stroke) {
      node.strokes = A.paint(n.stroke.c, dark);
      node.strokeAlign = 'INSIDE';
      node.strokeWeight = n.stroke.w;
      if (n.stroke.sides && node.type !== 'ELLIPSE') {
        node.strokeTopWeight = n.stroke.sides[0];
        node.strokeRightWeight = n.stroke.sides[1];
        node.strokeBottomWeight = n.stroke.sides[2];
        node.strokeLeftWeight = n.stroke.sides[3];
      }
    }
    const fx = [];
    if (n.elev) fx.push(...elevEffects(n.elev));
    if (n.shadow) {
      const c = rgb(n.shadow.c);
      fx.push({ type: 'DROP_SHADOW', color: { ...c, a: alphaOf(n.shadow.c) }, offset: { x: n.shadow.x, y: n.shadow.y }, radius: n.shadow.blur, spread: n.shadow.spread || 0, visible: true, blendMode: 'NORMAL' });
    }
    if (fx.length) node.effects = fx;
    if (n.op != null) node.opacity = n.op;
  };

  const label = (n, fallback) => {
    const base = n.n || fallback;
    return n.k ? `${base} · ${n.k}` : base;
  };
  const tag = (node, n) => {
    if (n.k) node.setSharedPluginData(NS, 'key', n.k);
    if (n.n) node.setSharedPluginData(NS, 'widget', n.n);
  };

  const matchStyle = (r) =>
    A.textStyles.find(
      (s) => s.size === r.fs && s.weight === r.fw && Math.abs((s.lh || 0) - (r.lh || 0)) < 0.02 && Math.abs((s.ls || 0) - (r.ls || 0)) < 0.02,
    );
  const ALIGN = { left: 'LEFT', start: 'LEFT', center: 'CENTER', right: 'RIGHT', end: 'RIGHT', justify: 'JUSTIFIED' };

  A.build = async (n, parent, ox, oy, ctx) => {
    const x = n.x - ox, y = n.y - oy;
    const w = Math.max(n.w, 0.01), h = Math.max(n.h, 0.01);
    const dark = ctx.dark;
    if (n.t === 'frame') {
      const node = figma.createFrame();
      parent.appendChild(node);
      node.x = x; node.y = y; node.resize(w, h);
      node.fills = n.fill ? A.paint(n.fill, dark) : [];
      node.clipsContent = !!n.clip;
      applyShape(node, n, dark);
      node.name = label(n, 'Group');
      tag(node, n);
      for (const c of n.children || []) await A.build(c, node, n.x, n.y, ctx);
      return node;
    }
    if (n.t === 'rect' || n.t === 'ellipse') {
      const node = n.t === 'ellipse' ? figma.createEllipse() : figma.createRectangle();
      parent.appendChild(node);
      node.x = x; node.y = y; node.resize(w, h);
      node.fills = n.fill ? A.paint(n.fill, dark) : [];
      applyShape(node, n, dark);
      node.name = label(n, n.fill ? 'Fill' : 'Border');
      tag(node, n);
      return node;
    }
    if (n.t === 'image') {
      const node = figma.createRectangle();
      parent.appendChild(node);
      node.x = x; node.y = y; node.resize(w, h);
      node.fills = [{ type: 'IMAGE', imageHash: await A.image('/tree/' + n.img), scaleMode: 'FILL' }];
      node.name = label(n, 'Image');
      tag(node, n);
      return node;
    }
    if (n.t === 'icon') {
      const comp = A.icon(n.cp);
      const size = n.fs || Math.min(n.w, n.h);
      if (!comp) {
        ctx.missingIcons.add(n.cp);
        return null;
      }
      const inst = comp.createInstance();
      parent.appendChild(inst);
      inst.resize(size, size);
      inst.x = x + (n.w - size) / 2;
      inst.y = y + (n.h - size) / 2;
      for (const v of inst.children) v.fills = A.paint(n.c, dark);
      return inst;
    }
    if (n.t === 'text') {
      const node = figma.createText();
      parent.appendChild(node);
      const r0 = n.runs[0];
      const f0 = fontOf(r0.fw, r0.it);
      await loadFont(f0);
      node.fontName = f0;
      // A label drawn scaled down (a floated field label) comes through at
      // its full size in a shorter box: scale the type to match.
      const fs0 = r0.fs || 14;
      const expected = fs0 * (r0.lh || 1.172);
      const scale = n.lines <= 1 && n.runs.length === 1 && n.h < expected * 0.92 ? n.h / expected : 1;
      node.fontSize = Math.round(fs0 * scale * 100) / 100;
      node.characters = n.runs.map((r) => r.s).join('');
      if (r0.lh) node.lineHeight = { unit: 'PIXELS', value: Math.round(fs0 * scale * r0.lh * 100) / 100 };
      if (r0.ls) node.letterSpacing = { unit: 'PIXELS', value: r0.ls * scale };
      node.fills = A.paint(r0.c, dark);
      if (r0.strike) node.textDecoration = 'STRIKETHROUGH';
      if (r0.under) node.textDecoration = 'UNDERLINE';
      const st = n.runs.length === 1 && scale === 1 ? matchStyle(r0) : null;
      if (st) await node.setTextStyleIdAsync(st.id);
      if (n.runs.length > 1) {
        let off = 0;
        for (const r of n.runs) {
          const end = off + r.s.length;
          if (end > off) {
            const f = fontOf(r.fw, r.it);
            await loadFont(f);
            node.setRangeFontName(off, end, f);
            node.setRangeFontSize(off, end, r.fs || 14);
            node.setRangeFills(off, end, A.paint(r.c, dark));
            if (r.strike) node.setRangeTextDecoration(off, end, 'STRIKETHROUGH');
            if (r.under) node.setRangeTextDecoration(off, end, 'UNDERLINE');
          }
          off = end;
        }
      }
      const align = ALIGN[n.align] || 'LEFT';
      node.textAlignHorizontal = align;
      // Figma sets Roboto a hair wider or narrower than Flutter did, so a box
      // the text only just fitted gets a little room instead of a new wrap.
      node.textAutoResize = 'WIDTH_AND_HEIGHT';
      const natural = node.width;
      const slack = Math.max(2, n.w * 0.03);
      if (n.lines <= 1 && (!n.ell || natural <= n.w + slack)) {
        // one line that fits: leave it hugging its text
      } else if (n.ell) {
        node.textAutoResize = 'HEIGHT';
        node.resize(w, node.height);
        node.textTruncation = 'ENDING';
        node.maxLines = n.max || n.lines || 1;
      } else {
        node.textAutoResize = 'HEIGHT';
        node.resize(w + 2, node.height);
      }
      node.x = align === 'CENTER' ? x + (n.w - node.width) / 2 : align === 'RIGHT' ? x + n.w - node.width : x;
      node.y = y + (n.h - node.height) / 2;
      if (n.k) node.setSharedPluginData(NS, 'key', n.k);
      return node;
    }
    return null;
  };

  // ------------------------------------------------------------ screens
  A.screens = A.screens || {};

  A.buildScreen = async (e, parent, x, y) => {
    const base = e.file.replace('.png', '');
    const tree = await getJson('/tree/' + base + '.json');
    const dark = e.section.startsWith('11');
    const f = figma.createFrame();
    parent.appendChild(f);
    f.x = x; f.y = y;
    f.resize(tree.w, tree.h);
    f.name = e.route ? `${e.title}  ·  ${e.route}` : e.title;
    f.fills = A.paint(A.tokens[dark ? 'dark' : 'light'].scheme.surface, dark);
    f.clipsContent = true;
    f.setSharedPluginData(NS, 'screen', e.id);
    const ctx = { dark, missingIcons: new Set() };
    for (const c of tree.children) await A.build(c, f, 0, 0, ctx);
    if (tree.h > 800) {
      const fold = figma.createLine();
      f.appendChild(fold);
      fold.x = 0; fold.y = 800; fold.resize(tree.w, 0);
      fold.strokes = [{ type: 'SOLID', color: { r: 0.9, g: 0.2, b: 0.5 } }];
      fold.dashPattern = [6, 6];
      fold.strokeWeight = 1;
      fold.name = 'Fold: first screen ends here (360 x 800)';
      fold.locked = true;
    }
    const ref = figma.createRectangle();
    f.appendChild(ref);
    ref.x = 0; ref.y = 0; ref.resize(tree.w, tree.h);
    ref.fills = [{ type: 'IMAGE', imageHash: await A.image('/screens/' + e.file), scaleMode: 'FILL' }];
    ref.name = 'As built (screenshot, hidden)';
    ref.visible = false;
    ref.locked = true;
    A.screens[e.id] = f.id;
    if (ctx.missingIcons.size) A.progress.errors.push(e.id + ' missing icons ' + [...ctx.missingIcons].join(','));
    return f;
  };

  A.layout = (entries) => {
    const groups = new Map();
    for (const e of entries) {
      if (!groups.has(e.section)) groups.set(e.section, []);
      groups.get(e.section).push(e);
    }
    return groups;
  };

  A.GAP = 120;
  A.PAD = 120;
  A.TOP = 260;

  // Creates the sections and builds every screen; returns when done.
  A.buildAll = async (entries, startY) => {
    const page = A.pages.screens;
    await figma.setCurrentPageAsync(page);
    A.progress = { done: 0, total: entries.length, errors: [], stage: 'screens' };
    A.sections = A.sections || {};
    let sy = startY || 0;
    for (const [name, list] of A.layout(entries)) {
      const maxH = Math.max(...list.map((e) => e.h || 800));
      const sec = figma.createSection();
      page.appendChild(sec);
      sec.name = name.replace(/^\d+\s+/, '');
      sec.x = 0; sec.y = sy;
      sec.resizeWithoutConstraints(A.PAD * 2 + list.length * 360 + (list.length - 1) * A.GAP, A.TOP + maxH + A.PAD);
      A.sections[name] = sec.id;
      let x = A.PAD;
      for (const e of list) {
        try {
          await A.buildScreen(e, sec, x, A.TOP);
        } catch (err) {
          A.progress.errors.push(e.file + ': ' + String(err).slice(0, 200));
        }
        x += 360 + A.GAP;
        A.progress.done++;
      }
      sy += sec.height + 200;
    }
    A.progress.stage = 'screens done';
    return A.progress;
  };
})();
'lib loaded';
