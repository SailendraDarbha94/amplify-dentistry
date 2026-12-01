// Entry point of the Figma side: loads the other scripts from the export
// server and defines AMP.run(), which builds the whole board in the open
// file; update.js adds AMP.update(), which refreshes some screens of a board
// that exists. README.md has the lines to paste into the browser console.
const A = (window.AMP = { base: window.AMP_BASE || 'http://127.0.0.1:8765' });
const AsyncFunction = (async function () {}).constructor;
for (const file of ['lib', 'setup', 'flow', 'ds', 'update']) {
  const code = await (await fetch(`${A.base}/js/${file}.js`, { cache: 'no-store' })).text();
  await new AsyncFunction(code)();
}

A.COLLECTIONS = ['Colour · Light', 'Colour · Dark', 'Size'];

// What a build would overwrite in this file: an empty list means it is safe.
A.check = async () => {
  const found = [];
  for (const name of Object.values(A.PAGE_NAMES)) {
    const page = figma.root.children.find((p) => p.name === name);
    if (!page) continue;
    if (page.loadAsync) await page.loadAsync();
    if (page.children.length) found.push(`page "${name}" has ${page.children.length} top-level layers`);
  }
  const collections = (await figma.variables.getLocalVariableCollectionsAsync()).filter((c) => A.COLLECTIONS.includes(c.name));
  if (collections.length) found.push(`variable collections ${collections.map((c) => `"${c.name}"`).join(', ')} would be reset to the app's values`);
  const styles = (await figma.getLocalTextStylesAsync()).filter((s) => s.name.startsWith('Type/'));
  if (styles.length) found.push(`${styles.length} text styles named Type/... would be reset to the app's values`);
  return found;
};

// Builds the board. In a file that already holds one it stops, unless
// called as AMP.run({ replace: true }), which wipes the three pages and
// resets the variables and text styles: design work done in them is lost.
A.run = async (opts = {}) => {
  const found = await A.check();
  if (found.length && !opts.replace) {
    throw new Error(
      `This file already holds work a build would overwrite:\n- ${found.join('\n- ')}\n` +
        'Open a new empty Figma file and run the build there, or call AMP.run({ replace: true }) to wipe those pages and reset those variables and styles.',
    );
  }
  const r = {};
  const step = (name) => console.log(`[ampdent] ${name}`);
  r.pages = await A.setupPages();
  if (opts.replace) {
    for (const page of Object.values(A.pages)) {
      await figma.setCurrentPageAsync(page);
      for (const child of [...page.children]) child.remove();
    }
  }
  step('tokens');
  r.tokens = await A.setupTokens();
  await A.setupIcons();
  A.manifest = await A.getJson('/manifest.json');
  A.buildDate = new Date().toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' });
  A.screens = {};
  A.sections = {};
  step(`screens (${A.manifest.length})`);
  await A.buildAll(A.manifest, 0);
  r.screens = Object.keys(A.screens).length;
  await figma.setCurrentPageAsync(A.pages.screens);
  step('flow map, arrows and links');
  r.map = await A.buildFlowMap(0, 0);
  r.arrows = await A.buildSectionArrows();
  r.links = await A.buildPrototype();
  A.arrange();
  step('design system');
  r.designSystem = await A.buildDesignSystem();
  step('screenshots');
  r.screenshots = await A.buildAsBuilt();
  await figma.setCurrentPageAsync(A.pages.screens);
  figma.currentPage.selection = [];
  figma.viewport.scrollAndZoomIntoView(A.pages.screens.children);
  r.problems = A.progress.errors;
  step('done');
  return r;
};
