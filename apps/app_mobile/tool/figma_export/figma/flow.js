// Flow map, arrows between screens and click-through links.
(() => {
  const A = window.AMP;
  const NS = 'ampdent';
  const INK = { r: 0.09, g: 0.11, b: 0.12 };
  const GREY = { r: 0.42, g: 0.47, b: 0.48 };
  const TEAL = { r: 0.0, g: 0.41, b: 0.45 };

  // from, to, label, how the tap is found in the source screen
  A.EDGES = [
    ['onboarding_clinic', 'onboarding_clinic_filled', 'Fill in', null],
    ['onboarding_clinic_filled', 'onboarding_dentist', 'Next', { key: 'onboarding-next' }],
    ['onboarding_dentist', 'onboarding_chairs', 'Next', { key: 'onboarding-next' }],
    ['onboarding_chairs', 'today_empty', 'Finish', { key: 'onboarding-next' }],
    ['today', 'dantai_home', 'dantAI', { key: 'qa-dantai-home' }],
    ['dantai_home', 'dantai', 'Tap the patient', { key: 'dantai-pick-patient-1' }],
    ['dantai_home', 'patient_new', 'New patient', { key: 'dantai-pick-new' }],
    ['today', 'recall', 'Recall', { key: 'qa-recall' }],
    ['today', 'lab', 'Lab', { key: 'qa-lab' }],
    ['today', 'compliance', 'Compliance', { key: 'qa-compliance' }],
    ['today', 'patient_new', 'New patient', { key: 'qa-new-patient' }],
    ['today', 'appointment_new', 'Appointment', { key: 'qa-new-appointment' }],
    ['today', 'appointment', 'Tap an appointment', { key: 'today-appointment-appt-2' }],
    ['today', 'patient_hub', 'Start visit', { key: 'start-visit-appt-2' }],
    ['today', 'settings', 'Gear', { icon: 'Icon/settings_outlined' }],
    ['lab', 'lab_case', 'Open case', { key: 'lab-case-row-case-1' }],
    ['lab', 'lab_new', 'New case', { key: 'lab-new-case' }],
    ['recall', 'patient_hub', 'Open patient', { key: 'recall-row-recall-1' }],
    ['recall', 'appointment_new', 'Book', { key: 'recall-book-recall-1' }],
    ['patients', 'patient_new', 'New', { key: 'patients-new' }],
    ['patients', 'patient_hub', 'Tap a patient', { key: 'patient-row-patient-1' }],
    ['patient_new', 'patient_hub', 'Save', { key: 'patient-save' }],
    ['patient_hub', 'patient_edit', 'Edit', { key: 'patient-edit' }],
    ['patient_edit', 'patient_hub', 'Save', { key: 'patient-save' }],
    ['patient_hub', 'chart', 'Chart', { key: 'qa-chart' }],
    ['patient_hub', 'plans', 'Plan', { key: 'qa-plan' }],
    ['patient_hub', 'consents', 'Consent', { key: 'qa-consent' }],
    ['patient_hub', 'notes', 'Notes', { key: 'qa-notes' }],
    ['patient_hub', 'rx_list', 'Prescriptions', { key: 'qa-prescriptions' }],
    ['patient_hub', 'billing', 'Billing', { key: 'qa-billing' }],
    ['patient_hub', 'appointment_new', 'Appointment', { key: 'qa-appointment' }],
    ['patient_hub', 'dantai', 'dantAI', { key: 'qa-dantai' }],
    ['dantai', 'dantai_review', 'Review draft', { key: 'dantai-review' }],
    ['dantai_review', 'dantai', 'Dictate more', { key: 'dantai-dictate-more' }],
    ['dantai_review', 'rx_new', 'Approve', { key: 'dantai-approve' }],
    ['chart', 'chart_finding_sheet', 'Tap a tooth', { key: 'chart-odontogram' }],
    ['chart_finding_sheet', 'chart_procedure_sheet', 'Procedure tab', { text: 'Procedure' }],
    ['chart_procedure_sheet', 'chart_finding_sheet', 'Finding tab', { text: 'Finding' }],
    ['chart', 'perio', 'Perio', { key: 'chart-perio' }],
    ['chart', 'invoice_new', 'Add to bill', { key: 'proc-bill-proc-2' }],
    ['notes', 'note_new', 'New note', { key: 'notes-new' }],
    ['notes', 'note_detail', 'Open note', { key: 'note-row-note-1' }],
    ['notes', 'note_history', 'Medical history', null],
    ['rx_list', 'rx_new', 'New', { key: 'rx-new' }],
    ['rx_list', 'rx_detail', 'Open', { key: 'rx-row-rx-1' }],
    ['rx_new', 'rx_detail', 'Save', { key: 'rx-save' }],
    ['plans', 'plan_builder', 'Open plan', { key: 'plan-row-plan-1' }],
    ['plan_builder', 'plan_add_line_sheet', 'Add line', { key: 'plan-add-line' }],
    ['plan_builder', 'plan_menu', 'Menu', { key: 'plan-menu' }],
    ['consents', 'consent_new', 'New', { key: 'consent-new' }],
    ['consents', 'consent_detail', 'Open', { key: 'consent-row-consent-1' }],
    ['consent_new', 'consent_detail', 'Sign and save', null],
    ['billing', 'invoice_new', 'New invoice', { key: 'billing-new-invoice' }],
    ['billing', 'invoice_detail', 'Open invoice', { key: 'invoice-row-inv-1' }],
    ['invoice_new', 'invoice_detail', 'Issue', { key: 'invoice-issue' }],
    ['invoice_detail', 'invoice_pay_sheet', 'Record payment', { key: 'invoice-pay' }],
    ['schedule', 'appointment_new', 'New', { key: 'schedule-new' }],
    ['schedule', 'appointment', 'Tap a block', { key: 'schedule-block-appt-2' }],
    ['appointment_new', 'appointment', 'Save', null],
    ['appointment', 'patient_hub', 'Open patient', { key: 'appt-patient-link' }],
    ['more', 'recall', 'Recall', { key: 'more-/recall' }],
    ['more', 'lab', 'Lab', { key: 'more-/lab' }],
    ['more', 'compliance', 'Compliance', { key: 'more-/compliance' }],
    ['more', 'export', 'Export', { key: 'more-/export' }],
    ['more', 'audit', 'Audit log', { key: 'more-/audit' }],
    ['more', 'settings', 'Settings', { key: 'more-/settings' }],
    ['export', 'data_ownership', 'Data ownership', { key: 'export-ownership' }],
    ['export', 'audit', 'Audit log', { key: 'export-audit' }],
    ['settings', 'settings_account', 'Account', { key: 'settings-/settings/account' }],
    ['settings', 'settings_app_lock', 'App lock', { key: 'settings-/settings/app-lock' }],
    ['settings', 'settings_whatsapp', 'WhatsApp', { key: 'settings-/settings/whatsapp' }],
    ['settings', 'settings_dantai', 'dantAI', { key: 'settings-/settings/dantai' }],
    ['settings', 'settings_clinic', 'Clinic', { key: 'settings-/settings/clinic' }],
    ['settings', 'settings_members', 'Members', { key: 'settings-/settings/members' }],
    ['settings', 'settings_gst', 'GST', { key: 'settings-/settings/gst' }],
    ['settings', 'settings_chairs', 'Chairs', { key: 'settings-/settings/chairs' }],
    ['settings', 'settings_labs', 'Labs', { key: 'settings-/settings/labs' }],
    ['settings', 'settings_notation', 'Notation', { key: 'settings-/settings/notation' }],
    ['settings', 'settings_about', 'About', { key: 'settings-/settings/about' }],
    ['settings_gst', 'settings_gst_add_rate', 'Add rate', { key: 'gst-add-goods' }],
    ['settings_account', 'sign_in', 'Sign in', null],
    ['settings_account', 'sync_repair', 'Repair', null],
    ['settings_about', 'export', 'Export', { key: 'about-export' }],
  ];

  // The map's tree: each screen under the one it is first reached from.
  A.TREE = {
    start: ['onboarding_clinic', 'tabs'],
    onboarding_clinic: ['onboarding_dentist'],
    onboarding_dentist: ['onboarding_chairs'],
    onboarding_chairs: ['today_empty'],
    tabs: ['today', 'patients', 'schedule', 'more'],
    today: ['dantai_home', 'recall', 'lab'],
    lab: ['lab_case', 'lab_new'],
    patients: ['patient_new', 'patient_hub'],
    patient_hub: ['patient_edit', 'dantai', 'chart', 'notes', 'rx_list', 'plans', 'consents', 'billing'],
    dantai: ['dantai_review'],
    chart: ['chart_finding_sheet', 'chart_procedure_sheet', 'perio'],
    notes: ['note_new', 'note_detail', 'note_history'],
    rx_list: ['rx_new', 'rx_detail'],
    plans: ['plan_builder'],
    plan_builder: ['plan_add_line_sheet', 'plan_menu'],
    consents: ['consent_new', 'consent_detail'],
    billing: ['invoice_new', 'invoice_detail'],
    invoice_detail: ['invoice_pay_sheet'],
    schedule: ['appointment_new', 'appointment'],
    more: ['compliance', 'export', 'settings'],
    export: ['data_ownership', 'audit'],
    settings: ['settings_account', 'settings_app_lock', 'settings_whatsapp', 'settings_dantai', 'settings_clinic', 'settings_members', 'settings_gst', 'settings_chairs', 'settings_labs', 'settings_notation', 'settings_about'],
    settings_account: ['sign_in', 'sync_repair'],
    settings_gst: ['settings_gst_add_rate'],
  };
  const VIRTUAL = { start: 'App start', tabs: 'Bottom navigation' };
  const TINT = {
    '1': { r: 0.93, g: 0.91, b: 0.98 }, '2': { r: 0.86, g: 0.95, b: 0.96 }, '3': { r: 0.89, g: 0.95, b: 0.89 },
    '4': { r: 0.99, g: 0.93, b: 0.86 }, '5': { r: 0.99, g: 0.96, b: 0.84 }, '6': { r: 0.95, g: 0.9, b: 0.96 },
    '7': { r: 0.87, g: 0.93, b: 0.99 }, '8': { r: 0.98, g: 0.9, b: 0.9 }, '9': { r: 0.92, g: 0.93, b: 0.94 }, '10': { r: 0.9, g: 0.93, b: 0.97 },
  };

  const text = async (parent, chars, size, weight, color) => {
    const t = figma.createText();
    parent.appendChild(t);
    const f = A.fontOf(weight, false);
    await A.loadFont(f);
    t.fontName = f;
    t.fontSize = size;
    t.characters = chars;
    t.fills = [{ type: 'SOLID', color: color || INK }];
    return t;
  };
  A.text = text;

  const arrow = async (parent, pts, opts = {}) => {
    const v = figma.createVector();
    parent.appendChild(v);
    const minX = Math.min(...pts.map((p) => p[0])), minY = Math.min(...pts.map((p) => p[1]));
    v.x = minX; v.y = minY;
    await v.setVectorNetworkAsync({
      vertices: pts.map((p, i) => ({ x: p[0] - minX, y: p[1] - minY, strokeCap: i === pts.length - 1 && !opts.noHead ? 'ARROW_EQUILATERAL' : 'NONE', strokeJoin: 'ROUND', cornerRadius: i > 0 && i < pts.length - 1 ? 10 : 0 })),
      segments: pts.slice(1).map((_, i) => ({ start: i, end: i + 1 })),
      regions: [],
    });
    v.strokes = [{ type: 'SOLID', color: opts.color || TEAL }];
    v.strokeWeight = opts.weight || 2;
    if (opts.dashed) v.dashPattern = [6, 5];
    v.name = opts.name || 'Arrow';
    return v;
  };
  A.arrow = arrow;

  // ------------------------------------------------------------ flow map
  A.buildFlowMap = async (x, y) => {
    const page = A.pages.screens;
    const byId = Object.fromEntries(A.manifest.map((e) => [e.id, e]));
    const BW = 220, BH = 58, HG = 90, VG = 14;
    const pos = {};
    let leaf = 0;
    const place = (id, depth) => {
      const kids = (A.TREE[id] || []).filter((k) => VIRTUAL[k] || byId[k]);
      if (!kids.length) {
        pos[id] = { x: depth * (BW + HG), y: leaf * (BH + VG) };
        leaf++;
        return;
      }
      for (const k of kids) place(k, depth + 1);
      const ys = kids.map((k) => pos[k].y);
      pos[id] = { x: depth * (BW + HG), y: (Math.min(...ys) + Math.max(...ys)) / 2 };
    };
    place('start', 0);
    const sec = figma.createSection();
    page.appendChild(sec);
    sec.name = 'Flow map';
    sec.x = x; sec.y = y;
    const W = Math.max(...Object.values(pos).map((p) => p.x)) + BW, H = Math.max(...Object.values(pos).map((p) => p.y)) + BH;
    const PAD = 100, TOP = 220;
    sec.resizeWithoutConstraints(W + PAD * 2, H + TOP + PAD);
    // One frame holds the map, so its boxes do not each get a name label
    // on the canvas the way a section's own frames do.
    const map = figma.createFrame();
    sec.appendChild(map);
    map.name = 'Map';
    map.fills = [];
    map.clipsContent = false;
    map.x = 0; map.y = 0;
    map.resize(sec.width, sec.height);
    const title = await text(map, 'How the screens connect', 40, 700);
    title.x = PAD; title.y = 60;
    const sub = await text(map, 'Each box is a screen on this page: click its name to jump to it. Solid lines are taps; boxes with a dashed edge are sheets and dialogs. Press play (top right) to click through the same paths on the screens themselves.', 16, 400, GREY);
    sub.x = PAD; sub.y = 118; sub.resize(Math.min(W, 1100), sub.height); sub.textAutoResize = 'HEIGHT';
    const inbound = {};
    const treeEdge = new Set();
    for (const [p, kids] of Object.entries(A.TREE)) for (const k of kids) treeEdge.add(p + '>' + k);
    for (const [from, to] of A.EDGES) {
      if (treeEdge.has(from + '>' + to) || !byId[from] || !byId[to]) continue;
      (inbound[to] = inbound[to] || new Set()).add(byId[from].title);
    }
    for (const [id, p] of Object.entries(pos)) {
      const e = byId[id];
      const b = figma.createFrame();
      map.appendChild(b);
      b.x = PAD + p.x; b.y = TOP + p.y; b.resize(BW, BH);
      b.cornerRadius = 10;
      b.name = e ? e.title : VIRTUAL[id];
      const sheet = e && /sheet|menu|add_rate/.test(id);
      b.fills = [{ type: 'SOLID', color: e ? TINT[e.section.split(' ')[0]] || TINT['9'] : INK }];
      b.strokes = [{ type: 'SOLID', color: e ? GREY : INK }];
      b.strokeWeight = 1;
      if (sheet) b.dashPattern = [5, 4];
      const t = await text(b, e ? e.title : VIRTUAL[id], 13, 600, e ? INK : { r: 1, g: 1, b: 1 });
      t.x = 12; t.y = e ? 8 : 20;
      if (e && A.screens[id]) {
        t.setRangeHyperlink(0, t.characters.length, { type: 'NODE', value: A.screens[id] });
        t.setRangeTextDecoration(0, t.characters.length, 'NONE');
      }
      if (e) {
        const also = inbound[id] ? '  ·  also from ' + [...inbound[id]].slice(0, 3).join(', ') : '';
        const r = await text(b, (e.route || '') + also, 9.5, 400, GREY);
        r.x = 12; r.y = 30; r.resize(BW - 24, r.height); r.textAutoResize = 'HEIGHT'; r.textTruncation = 'ENDING'; r.maxLines = 2;
      }
    }
    const labelOf = {};
    for (const [from, to, label] of A.EDGES) labelOf[from + '>' + to] = label;
    for (const [p, kids] of Object.entries(A.TREE)) {
      if (!pos[p]) continue;
      for (const k of kids) {
        if (!pos[k]) continue;
        const x1 = PAD + pos[p].x + BW, y1 = TOP + pos[p].y + BH / 2;
        const x2 = PAD + pos[k].x, y2 = TOP + pos[k].y + BH / 2;
        const mid = x1 + HG / 2;
        const pts = Math.abs(y1 - y2) < 1 ? [[x1, y1], [x2 - 2, y2]] : [[x1, y1], [mid, y1], [mid, y2], [x2 - 2, y2]];
        await arrow(map, pts, { color: GREY, weight: 1.5, name: `${p} > ${k}` });
        const lab = labelOf[p + '>' + k];
        if (lab) {
          const t = await text(map, lab, 9.5, 500, TEAL);
          t.x = x2 - 4 - t.width; t.y = y2 - 14;
        }
      }
    }
    A.flowMapId = sec.id;
    return { boxes: Object.keys(pos).length, w: sec.width, h: sec.height };
  };

  // ---------------------------------------------- arrows inside a section
  A.buildSectionArrows = async () => {
    const byId = Object.fromEntries(A.manifest.map((e) => [e.id, e]));
    let n = 0;
    for (const [name, list] of A.layout(A.manifest)) {
      const sec = await figma.getNodeByIdAsync(A.sections[name]);
      if (!sec) continue;
      const index = Object.fromEntries(list.map((e, i) => [e.id, i]));
      const xOf = (i) => A.PAD + i * (360 + A.GAP);
      let lane = 0;
      const seen = new Set();
      for (const [from, to, label] of A.EDGES) {
        if (!(from in index) || !(to in index) || !byId[from] || !byId[to]) continue;
        const pair = [from, to].sort().join('|');
        const back = seen.has(pair);
        seen.add(pair);
        const i = index[from], j = index[to];
        if (j === i + 1 && !back) {
          const y = A.TOP + 380;
          await arrow(sec, [[xOf(i) + 360 + 10, y], [xOf(j) - 12, y]], { name: `${from} > ${to}` });
          const t = await text(sec, label, 12, 600, TEAL);
          t.textAlignHorizontal = 'CENTER';
          t.resize(A.GAP - 16, t.height); t.textAutoResize = 'HEIGHT';
          t.x = xOf(i) + 360 + 8; t.y = y - 12 - t.height;
        } else {
          const y = A.TOP - 54 - (lane % 7) * 22;
          lane++;
          const x1 = xOf(i) + 180 + (j > i ? 40 : -40) + (lane % 3) * 8, x2 = xOf(j) + 180 + (j > i ? -40 : 40) - (lane % 3) * 8;
          await arrow(sec, [[x1, A.TOP - 30], [x1, y], [x2, y], [x2, A.TOP - 30]], { name: `${from} > ${to}`, weight: 1.5, dashed: back });
          const t = await text(sec, label, 11, 600, TEAL);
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

  // Sections in rows, flow map first.
  A.arrange = () => {
    const page = A.pages.screens;
    const order = ['Flow map', 'First run', 'Today', 'Patients', 'Chart', 'Notes and Rx', 'Plan and consent', 'Billing', 'Schedule', 'More', 'Settings', 'Dark theme'];
    const secs = order.map((n) => page.children.find((c) => c.type === 'SECTION' && c.name === n)).filter(Boolean);
    const MAXW = 9600, GAP = 320;
    let x = 0, y = 0, rowH = 0;
    for (const sec of secs) {
      if (x > 0 && x + sec.width > MAXW) { x = 0; y += rowH + GAP; rowH = 0; }
      sec.x = x; sec.y = y;
      x += sec.width + GAP;
      rowH = Math.max(rowH, sec.height);
    }
    return secs.length;
  };

  // --------------------------------------------------- click-through links
  A.buildPrototype = async () => {
    const out = { links: 0, nav: 0, back: 0, missed: [] };
    const nodeOf = async (id) => (A.screens[id] ? figma.getNodeByIdAsync(A.screens[id]) : null);
    const go = (to) => [{ trigger: { type: 'ON_CLICK' }, actions: [{ type: 'NODE', destinationId: to, navigation: 'NAVIGATE', transition: null, preserveScrollPosition: false }] }];
    const back = [{ trigger: { type: 'ON_CLICK' }, actions: [{ type: 'BACK' }] }];
    for (const [from, to, , how] of A.EDGES) {
      if (!how || !A.screens[from] || !A.screens[to]) continue;
      const f = await nodeOf(from);
      let node = null;
      if (how.key) node = f.findOne((n) => n.getSharedPluginData(NS, 'key') === how.key);
      else if (how.icon) { node = f.findOne((n) => n.type === 'INSTANCE' && n.name === how.icon); if (node && node.parent.type === 'FRAME' && node.parent !== f) node = node.parent; }
      else if (how.text) node = f.findOne((n) => n.type === 'TEXT' && n.characters === how.text);
      if (!node) { out.missed.push(from + '>' + to); continue; }
      try { await node.setReactionsAsync(go(A.screens[to])); out.links++; } catch (e) { out.missed.push(from + '>' + to + ' ' + String(e).slice(0, 60)); }
    }
    const tabs = ['today', 'patients', 'schedule', 'more'].map((t) => A.screens[t]);
    for (const e of A.manifest) {
      const f = await nodeOf(e.id);
      if (!f) continue;
      const dark = e.section.startsWith('11');
      const dests = f.findAll((n) => n.getSharedPluginData(NS, 'widget') === 'NavigationDestination').sort((a, b) => a.absoluteTransform[0][2] - b.absoluteTransform[0][2]);
      if (dests.length === 4 && !dark) {
        for (let i = 0; i < 4; i++) {
          // A tab cannot link to the screen it is on.
          if (!tabs[i] || tabs[i] === f.id) continue;
          try { await dests[i].setReactionsAsync(go(tabs[i])); out.nav++; } catch (err) { out.missed.push('tab ' + e.id + ' ' + i); }
        }
      }
      const backs = f.findAll((n) => (n.type === 'INSTANCE' && (n.name === 'Icon/arrow_back' || n.name === 'Icon/close')) || n.getSharedPluginData(NS, 'key') === 'tooth-sheet-close');
      for (const b of backs) {
        const target = b.type === 'INSTANCE' && b.parent.type === 'FRAME' && b.parent !== f ? b.parent : b;
        try { await target.setReactionsAsync(back); out.back++; } catch (err) {}
      }
    }
    const starts = [];
    if (A.screens.onboarding_clinic) starts.push({ nodeId: A.screens.onboarding_clinic, name: 'First run' });
    if (A.screens.today) starts.push({ nodeId: A.screens.today, name: 'Working clinic' });
    try { A.pages.screens.flowStartingPoints = starts; } catch (e) { out.missed.push('starting points: ' + String(e).slice(0, 80)); }
    return out;
  };
})();
'flow loaded';
