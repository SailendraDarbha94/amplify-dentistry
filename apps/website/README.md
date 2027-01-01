# Amplify Dentistry: website

The promotional page, the form a dentist uses to ask for an account, the
privacy notice that goes with it, and the private admin panel where the
request is approved. Plain HTML, CSS and browser modules: no framework and
no package to install. One small build step writes the server's address into
the pages, so that nothing of the live project is in the repository.

```
index.html        the page, with the account request form
privacy.html      what the form collects, why, where it is kept, how to have it deleted
admin.html        the admin panel: sign in, approve or decline (not linked, not indexed)
404.html          shown for an address that does not exist
styles.css        the page's styling; the colours are the app's own (packages/ui)
forms.css         the form, the plain pages and the admin panel
js/config.js      the three settings, empty here; the build writes the real ones
js/validate.js    the form's checks, the same as the server's
js/api.js         every call to the server, in one place
js/request-form.js, js/admin-panel.js   what the two pages do
js/home.js, js/admin.js, js/page.js     one entry per page
tool/build.mjs    the build: copies the pages into dist/ and writes dist/js/config.js
tool/preview.mjs  a local preview with a stand-in server
tests/            node --test; tests/browser/ drives a real Chrome
vercel.json       the build command, clean URLs and the security headers, for Vercel
robots.txt        lets search engines index the site, except /admin
images/           placeholder pictures, one per screenshot the page shows
```

## Open or closed

The site is built from three settings, read from the host's environment:

| Setting | Value |
|---|---|
| `SUPABASE_URL` | `https://<project-ref>.supabase.co` |
| `SUPABASE_ANON_KEY` | the project's publishable key (`sb_publishable_...`) or its older anon key |
| `SUPPORT_EMAIL` | the address the privacy notice gives for questions and deletion |

They are the names the app's `env.json` uses. Set **none** and the site is
what it was before: "coming soon", no form, and an admin page that says it is
not connected. Set **all three** and the form and the panel are on. Set only
some and the build stops and names what is missing. The build refuses a
secret (service role) key: everything it writes is public.

The server side has to be there first: migration `0023_account_requests.sql`
and the `account-approve` function (`docs/SETUP-CLOUD.md`, section 15). With
the settings on and the server not ready, the form answers "Something went
wrong on our side. Please try again later."

## Look at it

```bash
node apps/website/tool/preview.mjs        # needs Node 20 or later, nothing else
```

It prints the address and two sign-ins for the admin panel (one admin, one
not). The preview builds the site with the form on and serves it beside a
stand-in server that keeps its requests in memory, so nothing reaches a real
database. Pages are served with the headers of `vercel.json`, so anything the
security policy would block on the real site is blocked here too.
(`.claude/launch.json` at the repo root has the same command.)

## How a request becomes an account

1. A dentist types an email address and the clinic's name. The page checks
   both and calls `request_account`, the one thing an anonymous visitor can
   write. The answer is the same for a new and a known address. A hidden
   field catches simple robots; the server takes at most 30 requests an hour
   and keeps at most 300 waiting.
2. At `/admin`, a platform admin signs in with their own account
   (`app.platform_admins`, rows added by hand). Anyone else is turned away by
   the database, not by the page.
3. **Approve** asks once more, then the `account-approve` function creates
   the sign-in and answers with a temporary password. The panel shows it once:
   it is stored nowhere and cannot be shown again. The admin passes the two
   lines on. **Decline** marks the request; no message is sent either way.
4. The dentist signs in in the app and sets the clinic up there. Approving
   creates the sign-in only: no clinic, no member, no add-on.

The admin's session lives in the page's memory: closing or reloading the tab
signs out, and nothing is written to the browser's storage. Everything a
visitor typed is put on the page as text, never as HTML.

## Put it online

On Vercel: new project from this repository, root directory `apps/website`.
`vercel.json` sets the rest (framework "Other", build `node tool/build.mjs`,
output `dist`). Add the three settings under Settings > Environment Variables
when the form should open, and deploy again: the settings are read at build
time. Any other static host works the same way: run the build, serve `dist/`,
and send the headers of `vercel.json`.

Before it goes public:

- Read `privacy.html` as the owner. It names what is collected (the two
  fields), where it is kept (the project's region, Mumbai) and how to have it
  deleted; it has to stay true.
- Add the real address: a `<link rel="canonical">` and `og:url` in
  `index.html`, once the domain is decided.
- Add a share picture: a 1200 x 630 PNG and an `og:image` tag. There is none
  yet, so a shared link shows no preview picture.
- Read the copy once as the owner. Three lines are promises rather than
  descriptions: "Take a full copy any time", "We do not list your clinic in a
  directory and we do not market to your patients", and "English at launch.
  Hindi and Telugu are planned."

## Tests

```bash
cd apps/website
node --test                                   # the checks, the server calls, the build, the pages as files
node --test tests/browser/flow.browser.mjs    # both pages in a headless Chrome, against the preview
```

The browser test needs Chrome on the machine (`CHROME=/path/to/chrome` if it
is not on the PATH) and no package: `tests/browser/chrome.mjs` drives it over
the DevTools protocol. `PICTURES=<folder>` saves a screenshot of each step.
CI runs both (`.github/workflows/ci.yml`, job "Website").

## Replace the placeholder pictures

Each file in `images/` is a phone-shaped placeholder that names the screenshot
it stands for: `hero`, `chart`, `plan`, `notes`, `billing`, `schedule`,
`dantai`. To use a real screenshot, save it as a PNG of 720 x 1480 px (or any
picture with the same proportions) beside the placeholder and change the
`src` in `index.html` from `.svg` to `.png`. The Figma export
(`apps/app_mobile/tool/figma_export`) writes every screen as a 720 px wide
PNG, which is a ready source; crop those to the first screen.

## What it does not have

No analytics and no cookies. No mail: the admin passes the sign-in on by
hand, and a declined request gets no message. No captcha: the hidden field
and the server's limits are the whole defence, which is enough for a form
that can only add a waiting row. No password reset, and the app has no page
to change a password yet. The display font is loaded from Google Fonts;
everything else is in this folder.

The site stayed plain files when it grew the form and the panel, instead of
moving to Next.js as this page once suggested: three pages and two calls to
the server did not need a framework, and a site with no dependencies has
nothing to keep up to date. If it grows pricing, a blog or signed-in pages
for clinics, that is the time to move.
