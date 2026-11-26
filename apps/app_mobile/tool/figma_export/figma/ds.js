// Design system page (tokens, type, sizes, components lifted from the
// screens, icons) and the page of plain screenshots.
(() => {
  const A = window.AMP;
  const NS = 'ampdent';
  const INK = { r: 0.09, g: 0.11, b: 0.12 };
  const GREY = { r: 0.42, g: 0.47, b: 0.48 };
  const WHITE = { r: 1, g: 1, b: 1 };
  const solid = (c) => [{ type: 'SOLID', color: c }];
  const hexRgb = (h) => ({ r: parseInt(h.slice(1, 3), 16) / 255, g: parseInt(h.slice(3, 5), 16) / 255, b: parseInt(h.slice(5, 7), 16) / 255 });

  const stack = (parent, name, dir, gap, pad) => {
    const f = figma.createFrame();
    parent.appendChild(f);
    f.name = name;
    f.layoutMode = dir;
    f.itemSpacing = gap;
    f.paddingLeft = f.paddingRight = f.paddingTop = f.paddingBottom = pad || 0;
    f.primaryAxisSizingMode = 'AUTO';
    f.counterAxisSizingMode = 'AUTO';
    f.fills = [];
    return f;
  };
  const wrap = (parent, name, width, gap) => {
    const f = stack(parent, name, 'HORIZONTAL', gap, 0);
    f.layoutWrap = 'WRAP';
    f.counterAxisSpacing = gap;
    f.resize(width, 100);
    f.primaryAxisSizingMode = 'FIXED';
    f.counterAxisSizingMode = 'AUTO';
    return f;
  };
  const card = (parent, name, bg) => {
    const f = stack(parent, name, 'VERTICAL', 28, 48);
    f.fills = solid(bg || WHITE);
    f.cornerRadius = 24;
    return f;
  };

  A.buildDesignSystem = async () => {
    const page = A.pages.ds;
    await figma.setCurrentPageAsync(page);
    const t = A.tokens;
    const root = stack(page, 'Design system', 'VERTICAL', 64, 0);
    root.x = 0; root.y = 0;

    const head = stack(root, 'Header', 'VERTICAL', 12, 0);
    await A.text(head, 'AmpDent design system, as built', 56, 700);
    const intro = await A.text(head, 'Read from the app\'s theme (packages/ui) and its screens on ' + (A.buildDate || '') + '. Colours are variables and type is text styles: change one here and every screen on the Screens page follows. Seed colour ' + t.seed + ', Material 3, Roboto.', 18, 400, GREY);
    intro.resize(1200, intro.height); intro.textAutoResize = 'HEIGHT';

    // Colours
    for (const mode of ['light', 'dark']) {
      const dark = mode === 'dark';
      const bg = dark ? hexRgb(t.dark.scheme.surface) : WHITE;
      const fg = dark ? hexRgb(t.dark.scheme.onSurface) : INK;
      const sub = dark ? hexRgb(t.dark.scheme.onSurfaceVariant) : GREY;
      const c = card(root, 'Colour · ' + (dark ? 'Dark' : 'Light'), bg);
      await A.text(c, 'Colour · ' + (dark ? 'dark theme' : 'light theme'), 32, 700, fg);
      for (const group of ['scheme', 'semantic']) {
        await A.text(c, group === 'scheme' ? 'Material colour scheme (generated from the seed)' : 'Meaning colours (status, chart)', 16, 600, sub);
        const grid = wrap(c, group, 1320, 16);
        for (const item of A.varList[mode].filter((v) => v.name.startsWith(group + '/'))) {
          const sw = stack(grid, item.name, 'VERTICAL', 6, 0);
          const r = figma.createRectangle();
          sw.appendChild(r);
          r.resize(148, 72);
          r.cornerRadius = 10;
          r.fills = [figma.variables.setBoundVariableForPaint({ type: 'SOLID', color: hexRgb(item.hex) }, 'color', item.v)];
          r.strokes = solid(dark ? { r: 0.3, g: 0.33, b: 0.34 } : { r: 0.85, g: 0.87, b: 0.88 });
          r.strokeWeight = 1;
          r.name = 'Swatch';
          await A.text(sw, item.name.split('/')[1], 12, 600, fg);
          await A.text(sw, item.hex, 11, 400, sub);
        }
      }
    }

    // Type
    const type = card(root, 'Type');
    await A.text(type, 'Type · Roboto', 32, 700);
    for (const s of A.textStyles) {
      const row = stack(type, s.name, 'HORIZONTAL', 32, 0);
      row.counterAxisAlignItems = 'CENTER';
      const meta = await A.text(row, `${s.name}\n${s.size} / ${s.lh ? Math.round(s.size * s.lh) : 'auto'} · weight ${s.weight} · spacing ${s.ls}`, 12, 400, GREY);
      meta.resize(260, meta.height); meta.textAutoResize = 'HEIGHT';
      const spec = await A.text(row, 'Root canal treatment, molar · 36   ₹5,500', s.size, s.weight);
      await spec.setTextStyleIdAsync(s.id);
    }

    // Sizes
    const sizes = card(root, 'Spacing, radius, sizes');
    await A.text(sizes, 'Spacing, radius, tap sizes', 32, 700);
    const sp = stack(sizes, 'Spacing', 'HORIZONTAL', 32, 0);
    sp.counterAxisAlignItems = 'MAX';
    for (const [k, v] of Object.entries(t.spacing)) {
      const col = stack(sp, k, 'VERTICAL', 8, 0);
      const r = figma.createRectangle();
      col.appendChild(r);
      r.resize(v, v);
      r.fills = A.paint(t.light.scheme.primary);
      r.cornerRadius = Math.min(4, v / 4);
      await A.text(col, `${k} · ${v}`, 12, 500);
    }
    const rd = stack(sizes, 'Radius', 'HORIZONTAL', 32, 0);
    for (const [k, v] of Object.entries(t.radii)) {
      const col = stack(rd, k, 'VERTICAL', 8, 0);
      const r = figma.createRectangle();
      col.appendChild(r);
      r.resize(96, 64);
      r.cornerRadius = Math.min(v, 32);
      r.fills = A.paint(t.light.scheme.secondaryContainer);
      r.strokes = A.paint(t.light.scheme.outline);
      r.strokeWeight = 1;
      await A.text(col, `${k} · ${v}`, 12, 500);
    }
    await A.text(sizes, 'Rule for every screen: one-handed on a 360 x 800 phone, gloves on, tap targets at least 48 high; main actions 56 high.', 14, 400, GREY);

    // Components lifted from the screens
    const comps = card(root, 'Components');
    await A.text(comps, 'Components, lifted from the screens', 32, 700);
    const note = await A.text(comps, 'Each one is a copy of the real thing from a screen, turned into a component and named after its Flutter widget. The screens are not instances of these yet: use them to compose new screens.', 14, 400, GREY);
    note.resize(1200, note.height); note.textAutoResize = 'HEIGHT';
    const names = [
      'AppBar', 'NavigationBar', 'OfflineBanner', 'FilledButton', 'OutlinedButton', 'TextButton', 'BigActionButton', 'FloatingActionButton', 'IconButton',
      'SegmentedButton', 'ChoiceChip', 'FilterChip', 'ActionChip', 'InputChip', 'Chip', 'StatusBadge', 'Badge', 'DateChip',
      'TextField', 'TextFormField', 'SearchField', 'DropdownButtonFormField', 'Checkbox', 'CheckboxListTile', 'Switch', 'SwitchListTile', 'Radio', 'NumberPad',
      'Card', 'SectionCard', 'KpiTile', 'QuickActionTile', 'ListTile', 'LabeledValue', 'MoneyText', 'EmptyState', 'FormSection', 'TabBar',
      'AlertDialog', 'Dialog', 'BottomSheet', 'ConfirmSheet', 'PopupMenuItem', 'SnackBar',
    ];
    const lightScreens = [];
    for (const e of A.manifest) {
      if (e.section.startsWith('11') || !A.screens[e.id]) continue;
      const n = await figma.getNodeByIdAsync(A.screens[e.id]);
      if (n) lightScreens.push(n);
    }
    let made = 0;
    for (const name of names) {
      const variants = [];
      const sigs = new Set();
      for (const s of lightScreens) {
        if (variants.length >= 4) break;
        for (const n of s.findAll((x) => x.getSharedPluginData(NS, 'widget') === name)) {
          if (variants.length >= 4) break;
          if (n.width < 8 || n.height < 8 || n.height > 700) continue;
          const fill = n.fills && n.fills[0] ? JSON.stringify(n.fills[0].color) + (n.fills[0].opacity || 1) : 'none';
          const sig = `${Math.round(n.width / 24)}x${Math.round(n.height / 8)}|${fill}|${n.strokes && n.strokes.length}|${'children' in n ? n.children.length : 0}`;
          if (sigs.has(sig)) continue;
          sigs.add(sig);
          variants.push(n);
        }
      }
      if (!variants.length) continue;
      const group = stack(comps, name, 'VERTICAL', 12, 0);
      await A.text(group, name, 16, 600);
      const row = stack(group, name + ' variants', 'HORIZONTAL', 24, 0);
      row.layoutWrap = 'WRAP';
      row.counterAxisSpacing = 24;
      row.resize(1320, 100);
      row.primaryAxisSizingMode = 'FIXED';
      row.counterAxisSizingMode = 'AUTO';
      let i = 0;
      for (const v of variants) {
        i++;
        try {
          let c = v.clone();
          row.appendChild(c);
          if (c.type !== 'FRAME') {
            const holder = figma.createFrame();
            row.appendChild(holder);
            holder.resize(c.width, c.height);
            holder.fills = [];
            holder.appendChild(c);
            c.x = 0; c.y = 0;
            c = holder;
          }
          try { await c.setReactionsAsync([]); } catch (e) {}
          const comp = figma.createComponentFromNode(c);
          comp.name = variants.length > 1 ? `${name}/${i}` : name;
          made++;
        } catch (e) {
          A.progress.errors.push('component ' + name + ': ' + String(e).slice(0, 120));
        }
      }
    }

    // Icons
    const icons = card(root, 'Icons');
    await A.text(icons, `Icons in use (${A.iconComps.size}) · Material Icons, as vectors`, 32, 700);
    const inote = await A.text(icons, 'Every icon on the screens is an instance of one of these, named after its Flutter Icons constant.', 14, 400, GREY);
    inote.resize(1200, inote.height); inote.textAutoResize = 'HEIGHT';
    const grid = wrap(icons, 'Icon grid', 1320, 20);
    const sorted = [...A.iconComps.values()].sort((a, b) => a.name.localeCompare(b.name));
    for (const c of sorted) {
      const cell = stack(grid, c.name, 'VERTICAL', 8, 12);
      cell.resize(124, 80);
      cell.primaryAxisSizingMode = 'AUTO';
      cell.counterAxisSizingMode = 'FIXED';
      cell.counterAxisAlignItems = 'CENTER';
      cell.appendChild(c);
      const lab = await A.text(cell, c.name.replace('Icon/', ''), 10, 400, GREY);
      lab.textAlignHorizontal = 'CENTER';
      lab.resize(100, lab.height); lab.textAutoResize = 'HEIGHT';
    }
    if (A.iconHolder && !A.iconHolder.removed && A.iconHolder.children.length === 0) A.iconHolder.remove();
    figma.viewport.scrollAndZoomIntoView([root]);
    return { components: made, icons: sorted.length };
  };

  A.buildAsBuilt = async () => {
    const page = A.pages.built;
    await figma.setCurrentPageAsync(page);
    const head = await A.text(page, 'The app as built: plain screenshots', 48, 700);
    head.x = 0; head.y = -160;
    const sub = await A.text(page, 'Rendered from the code at 360 wide with demo data, each page at its full scroll height. The editable copies are on the Screens page; each of those also holds its screenshot as a hidden top layer.', 16, 400, GREY);
    sub.x = 0; sub.y = -90;
    let y = 0, n = 0;
    for (const [name, list] of A.layout(A.manifest)) {
      const label = await A.text(page, name.replace(/^\d+\s+/, ''), 28, 700);
      label.x = 0; label.y = y;
      let x = 0, maxH = 0;
      for (const e of list) {
        const f = figma.createFrame();
        page.appendChild(f);
        f.x = x; f.y = y + 80;
        f.resize(360, e.h);
        f.name = e.route ? `${e.title}  ·  ${e.route}` : e.title;
        f.fills = [{ type: 'IMAGE', imageHash: await A.image('/screens/' + e.file), scaleMode: 'FILL' }];
        x += 360 + 60;
        maxH = Math.max(maxH, e.h);
        n++;
      }
      y += maxH + 80 + 160;
    }
    figma.viewport.scrollAndZoomIntoView(page.children);
    return { shots: n };
  };
})();
'ds loaded';
