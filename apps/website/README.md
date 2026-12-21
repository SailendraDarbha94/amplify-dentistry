# Amplify Dentistry: promotional site

One static page that says what the app is and that it is coming soon. Plain
HTML and CSS: no framework, no build step, no JavaScript.

```
index.html      the page
404.html        shown for an address that does not exist
styles.css      all styling; the colours are the app's own (packages/ui)
favicon.svg     the mark used in the header and the browser tab
images/         placeholder pictures, one per screenshot the page shows
robots.txt      lets search engines index the site
vercel.json     clean URLs and a few security headers, for Vercel
```

## Look at it

```bash
python3 -m http.server 4173 --bind 127.0.0.1 --directory apps/website
```

Then open http://127.0.0.1:4173. (`.claude/launch.json` at the repo root has
the same command for the in-app preview.)

## Replace the placeholder pictures

Each file in `images/` is a phone-shaped placeholder that names the screenshot
it stands for: `hero`, `chart`, `plan`, `notes`, `billing`, `schedule`,
`dantai`. To use a real screenshot, save it as a PNG of 720 x 1480 px (or any
picture with the same proportions) beside the placeholder and change the
`src` in `index.html` from `.svg` to `.png`. The Figma export
(`apps/app_mobile/tool/figma_export`) writes every screen as a 720 px wide
PNG, which is a ready source; crop those to the first screen.

## Put it online

The folder is the site. On Vercel: new project from this repository, root
directory `apps/website`, framework preset "Other", no build command, no
output directory. Any other static host works the same way (Netlify,
Cloudflare Pages, GitHub Pages): serve this folder as it is.

Before it goes public:

- Add the real address: a `<link rel="canonical">` and `og:url` in
  `index.html`, once the domain is decided.
- Add a share picture: a 1200 x 630 PNG and an `og:image` tag. There is none
  yet, so a shared link shows no preview picture.
- Read the copy once as the owner. Three lines are promises rather than
  descriptions: "Take a full copy any time", "We do not list your clinic in a
  directory and we do not market to your patients", and "English at launch.
  Hindi and Telugu are planned."

## What it does not have

No sign-up or contact form, no analytics and no cookies: there is nothing to
collect yet, so there is no privacy notice either. The display font is loaded
from Google Fonts; everything else is in this folder. When the site needs
more than one page (pricing, a privacy notice, a demo request), move it to
the Next.js conventions of the darbhas repo rather than growing this folder.
