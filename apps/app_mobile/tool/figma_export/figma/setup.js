// What the screens are built from: the theme's tokens as variables and text
// styles, the board's three pages, and one component per icon.
(() => {
  const A = window.AMP;
  const NS = 'ampdent';
  const { rgb, fontOf, loadFont, getJson } = A;

  A.setupTokens = async () => {
    const t = (A.tokens = await getJson('/tokens.json'));
    const cols = await figma.variables.getLocalVariableCollectionsAsync();
    const existing = await figma.variables.getLocalVariablesAsync();
    const mkCol = (name, modeName) => {
      const c = cols.find((x) => x.name === name) || figma.variables.createVariableCollection(name);
      try { c.renameMode(c.modes[0].modeId, modeName); } catch (e) {}
      return c;
    };
    const mkVar = (col, name, type, value) => {
      let v = existing.find((e) => e.name === name && e.variableCollectionId === col.id);
      if (!v) {
        try { v = figma.variables.createVariable(name, col, type); }
        catch (e) { v = figma.variables.createVariable(name, col.id, type); }
      }
      v.setValueForMode(col.modes[0].modeId, value);
      return v;
    };
    A.vars = { light: new Map(), dark: new Map() };
    A.varList = { light: [], dark: [] };
    for (const mode of ['light', 'dark']) {
      const col = mkCol(mode === 'light' ? 'Colour · Light' : 'Colour · Dark', mode === 'light' ? 'Light' : 'Dark');
      const order = [
        ...Object.entries(t[mode].scheme).map(([k, v]) => ['scheme/' + k, v]),
        ...Object.entries(t[mode].semantic).map(([k, v]) => ['semantic/' + k, v]),
      ];
      for (const [name, hex] of order) {
        const v = mkVar(col, name, 'COLOR', { ...rgb(hex), a: 1 });
        A.varList[mode].push({ name, hex, v });
        const key = hex.toLowerCase();
        if (!A.vars[mode].has(key)) A.vars[mode].set(key, v);
      }
    }
    const size = mkCol('Size', 'Default');
    for (const [k, v] of Object.entries(t.spacing)) mkVar(size, 'spacing/' + k, 'FLOAT', v);
    for (const [k, v] of Object.entries(t.radii)) mkVar(size, 'radius/' + k, 'FLOAT', v);

    const styles = await figma.getLocalTextStylesAsync();
    A.textStyles = [];
    for (const [name, s] of Object.entries(t.light.text)) {
      if (!s.size) continue;
      const fontName = fontOf(s.weight || 400, false);
      await loadFont(fontName);
      const st = styles.find((x) => x.name === 'Type/' + name) || figma.createTextStyle();
      st.name = 'Type/' + name;
      st.fontName = fontName;
      st.fontSize = s.size;
      st.lineHeight = s.height ? { unit: 'PIXELS', value: Math.round(s.size * s.height * 100) / 100 } : { unit: 'AUTO' };
      st.letterSpacing = { unit: 'PIXELS', value: s.spacing || 0 };
      A.textStyles.push({ id: st.id, name, size: s.size, weight: s.weight || 400, lh: s.height || null, ls: s.spacing || 0 });
    }
    for (const f of [fontOf(400), fontOf(500), fontOf(600), fontOf(700), fontOf(300), fontOf(400, true)]) await loadFont(f);
    return { light: A.varList.light.length, dark: A.varList.dark.length, text: A.textStyles.length };
  };

  // -------------------------------------------------------------- pages
  A.PAGE_NAMES = { screens: 'Screens and flow', ds: 'Design system', built: 'As built (screenshots)' };

  // The three pages of the board. An empty first page (a new file's
  // "Page 1") becomes the screens page; nothing else is reused by position.
  A.setupPages = async () => {
    A.pages = {};
    for (const [key, name] of Object.entries(A.PAGE_NAMES)) {
      let p = figma.root.children.find((x) => x.name === name);
      if (!p && key === 'screens') {
        const first = figma.root.children[0];
        if (first.loadAsync) await first.loadAsync();
        if (first.children.length === 0) { first.name = name; p = first; }
      }
      if (!p) {
        try { p = figma.createPage(); } catch (e) {
          throw new Error(`This file cannot take the page "${name}" (the free plan allows three pages a file). Run the build in a new empty file. ${e}`);
        }
        p.name = name;
      }
      A.pages[key] = p;
    }
    return Object.fromEntries(Object.entries(A.pages).map(([k, p]) => [k, p.name]));
  };

  // -------------------------------------------------------------- icons
  A.setupIcons = async () => {
    A.icons = { glyphs: (await getJson('/icon_glyphs.json')).glyphs, names: await getJson('/icon_names.json') };
    A.iconComps = new Map();
    const page = A.pages.ds;
    await figma.setCurrentPageAsync(page);
    let holder = page.findOne((n) => n.name === 'Icons used' && n.type === 'FRAME');
    if (!holder) {
      holder = figma.createFrame();
      page.appendChild(holder);
      holder.name = 'Icons used';
      holder.layoutMode = 'HORIZONTAL';
      holder.layoutWrap = 'WRAP';
      holder.itemSpacing = 24;
      holder.counterAxisSpacing = 24;
      holder.paddingLeft = holder.paddingRight = holder.paddingTop = holder.paddingBottom = 32;
      holder.resize(1200, 100);
      holder.primaryAxisSizingMode = 'FIXED';
      holder.counterAxisSizingMode = 'AUTO';
      holder.fills = [{ type: 'SOLID', color: { r: 1, g: 1, b: 1 } }];
      holder.cornerRadius = 16;
    } else {
      for (const c of holder.children) {
        const cp = c.getSharedPluginData(NS, 'cp');
        if (cp) A.iconComps.set(Number(cp), c);
      }
    }
    A.iconHolder = holder;
  };

  A.icon = (cp) => {
    let c = A.iconComps.get(cp);
    if (c) return c;
    const d = A.icons.glyphs[cp];
    if (!d) return null;
    const f = figma.createNodeFromSvg(
      `<svg width="24" height="24" viewBox="0 0 1000 1000" xmlns="http://www.w3.org/2000/svg"><path d="${d}" fill="#171D1E"/></svg>`,
    );
    A.iconHolder.appendChild(f);
    for (const v of f.children) v.constraints = { horizontal: 'SCALE', vertical: 'SCALE' };
    c = figma.createComponentFromNode(f);
    c.name = 'Icon/' + (A.icons.names[cp] || 'u' + cp.toString(16));
    c.fills = [];
    c.setSharedPluginData(NS, 'cp', String(cp));
    A.iconComps.set(cp, c);
    return c;
  };
})();
'setup loaded';
