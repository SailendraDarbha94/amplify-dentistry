# Figma export

Rebuilds the app's screens in Figma from the code, so design work starts from
what is actually built: every screen as editable layers, a map of how the
screens connect, and the theme as variables, text styles and components.

Run it again after the app changes to get a fresh board in a new Figma file.

## Run it

```bash
apps/app_mobile/tool/figma_export/export.sh --serve
```

This renders every screen with demo data (about five minutes, no simulator),
writes the export to `build/figma_export/` at the repo root, and serves that
folder on `http://127.0.0.1:8765`. Leave it running.

Then, in Chrome:

1. Create a **new, empty** Figma design file and open it.
2. Open the browser console (View > Developer > JavaScript Console).
3. Paste these lines:

```js
window.AMP_BASE = 'http://127.0.0.1:8765';
await new (async function () {}).constructor(await (await fetch(AMP_BASE + '/js/build.js')).text())();
await AMP.run();
```

The build takes about a minute and prints a summary. Stop the server with
Ctrl-C when it is done: the pictures are copied into the Figma file.

`AMP.run()` refuses to touch a file that already holds a board (pages with
layers, or the colour variables and `Type/...` text styles), because it would
overwrite design work done there. `AMP.run({ replace: true })` wipes the three
pages and resets those variables and styles; use it only on a file you mean to
throw away.

### Refreshing a board that exists

When a few screens changed or were added, there is no need to rebuild. Open
the board's file, export as above, and in place of `AMP.run()` name the
screens by their ids from `screens.dart`:

```js
await AMP.update(['today', 'dantai_home']);
```

A screen the board has is replaced where it stands; one it lacks is added at
the end of its section. Links that pointed at a replaced screen move to the
new one, the flow map is drawn again, new taps inside a section get their
arrow, and the screenshots page gets the new pictures. Nothing else is
touched: the variables and text styles are read, never reset, so design work
on them stays, and so does every screen not named. Work done by hand inside a
replaced screen is lost with it. If sections were moved by hand, none is
moved back: the result says so, and a widened section may then overlap its
neighbour.

## What ends up in Figma

- **Screens and flow**: each screen as a frame of real layers, grouped in
  sections, with arrows for the taps between them, a flow map whose boxes link
  to the screens, and click-through links for the prototype player. Layers are
  named after the Flutter widget and its `ValueKey` (`QuickActionTile ·
  qa-chart`). A page is drawn at its full scroll height; a dashed line marks
  the end of the 360 x 800 phone screen. Each frame carries its screenshot as a
  hidden top layer.
- **Design system**: light and dark colours as variables, the text theme as
  text styles, spacing and radii, components copied from the screens, and the
  icons in use as vector components.
- **As built (screenshots)**: the plain pictures.

## How it works

| File | Job |
| --- | --- |
| `capture.dart` | Drives the app through every screen. A widget test in all but name, so `melos run test` does not pick it up. |
| `screens.dart` | The screens to capture and their order on the board. |
| `seed.dart` | The demo clinic the screens show. |
| `dantai_demo.dart` | The scripted dictation the dantAI screens show. |
| `harness.dart` | Fonts, the phone-sized view, and `shot`, which saves a screen as a picture and as layers. |
| `dump*.dart` | Walks the render tree into JSON: frames, shapes, text, icons, and a bitmap for anything drawn in code. |
| `tokens.dart` | The theme as JSON. |
| `glyphs.swift` | Icon outlines as SVG paths (CoreText). |
| `figma/*.js` | Run in the Figma page: `setup.js` makes the variables, text styles, pages and icon components, `lib.js` builds the layers, `flow.js` the map, arrows and links, `ds.js` the design system, `update.js` refreshes named screens of an existing board; `build.js` loads them and runs the build. |
| `serve.py` | Local file server with the CORS headers the Figma page needs. |

The Figma scripts use the plugin API that the Figma web app exposes to the
page as `figma`. That worked in November 2026; if Figma stops exposing it, the
same scripts need wrapping in a small plugin.

## Keeping it current

- **New route:** add it to `screens.dart`. To show how it is reached, add the
  tap to `EDGES` (and `TREE`) in `figma/flow.js`; a tap is found by the
  widget's `ValueKey`, so the widget needs one.
- **New kind of record on a screen:** add it to `seed.dart`.
- **New shared widget that should appear as a component:** add its class name
  to the list in `figma/ds.js`.
- **A few screens only:** `FIGMA_EXPORT_ONLY=today,plan_menu ./export.sh`
  captures just those ids (`first_run` stands for the onboarding steps), which
  is the quick way to check a change to this tool. A board built from it holds
  only those screens.
- **A page that shows a session rather than stored records** (dantAI): script
  the session and capture after it, as `dantai_demo.dart` and the dantAI block
  of `capture.dart` do.
- **A sheet, menu or dialog:** add it to `overlayShots` in `screens.dart` with
  the page to open and the key of the widget to tap. A tap that lands on
  something else fails the capture of that overlay instead of saving the wrong
  picture.

`capture.log` in the export folder lists anything skipped. A screen that threw
while building is logged as a warning: its picture would show Flutter's red
error box.

## Limits

- macOS only (`swift` and CoreText read the icon font).
- Layers sit at fixed positions: no auto layout, so nothing reflows.
- What the app draws in code is a bitmap: the tooth chart, the perio grid,
  switches and checkboxes.
- Opaque colours are bound to the variables; see-through tints (state layers,
  disabled fills) keep their raw colour, because a bound colour loses its
  opacity.
- Dark colours live in their own variable collection: the free Figma plan
  allows one mode per collection. It also allows three pages per file, which
  the board uses up.
- There is no status bar, and times show in the zone of the machine that ran
  the export.
- The demo data comes from test fixtures (`packages/data/test/helpers.dart`,
  `test/helpers/test_env.dart`, `integration_test/smoke_support.dart`). A
  change there can break this tool; `melos run analyze` will say so.
