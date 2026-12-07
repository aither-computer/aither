# site

The website at [aither.computer](https://aither.computer). A Bend program
generates it: one HTML page with its style sheet inside. The site is pure
HTML: it has zero JavaScript, no cookie and no request to an other site.

Three things keep it so:

- `main.bend` stops the build when a page holds a script.
- The response header `Content-Security-Policy: default-src 'none'` tells
  the browser to run no script, also one that a proxy adds.
- The Cloudflare features that add scripts are off (see "No tracking").

## Build

Run these from the root of the repository:

```bash
mkdir -p site/dist
bend site/main.bend -o site/build
./site/build
cp site/assets/* site/dist/
```

The program writes `index.html`, `404.html`, `favicon.svg`, `_headers` and
`robots.txt` to `site/dist`.

To look at the result:

```bash
cd site/dist && python3 -m http.server 8951
```

## Deploy

The site is an assets-only Cloudflare Worker with the name `aither-computer`.
`cloudflare.config.ts` connects it to `aither.computer` and
`www.aither.computer`.

```bash
cd site
npm install        # one time: gets the cf CLI at the pinned version
npx cf deploy ./dist
```

Use `npx cf`, not a global `cf`. A global beta of the CLI cannot deploy a
directory.

## No tracking

The site must send nothing about a visitor to any party. The page has no
script and the response sets no cookie. Cloudflare can add scripts and
report headers to a proxied site, so these settings of the zone
`aither.computer` must stay off:

| Setting | State | What it added |
| --- | --- | --- |
| Web Analytics (automatic install) | off | A script from `static.cloudflareinsights.com` |
| JavaScript Detections (bot settings) | off | An inline script and a hidden frame |
| Network Error Logging | off | `nel` and `report-to` headers that send reports to Cloudflare |
| Speed Brain | off | A `speculation-rules` header and a request to `/cdn-cgi/speculation` |
| Email Address Obfuscation | off | A script on pages that show an email address |

To check the live site, load it in a browser and look at the network
panel: the only requests are the page and `favicon.svg`. This command
checks the response:

```bash
curl -s -A "Mozilla/5.0 (Macintosh) Chrome/130" -D - https://aither.computer/ \
  | grep -ciE '<script|^set-cookie|^nel:|^report-to|^speculation-rules'
```

The result must be 0.

## The files

| File | Contents |
| --- | --- |
| `art.bend` | The board: the circuit picture of the first screen, and the mark. |
| `page.bend` | The page: the style sheet, the sections, the security headers. |
| `main.bend` | Writes the files to `site/dist`. |
| `assets/og.png` | The picture for link previews (1200 by 630). |
| `cloudflare.config.ts`, `package.json` | The deploy settings. |

## The brand

- A flat green field (`#109d52`) and deep green panels (`#0a6e39`).
- Light green line work of a circuit board (`#62c98c`): chips, bundles of
  traces with 45 degree corners, grids of letters.
- A heavy white sans-serif for titles. A monospace in dashed boxes for
  labels.
- White body text sits only on the deep green, where the contrast is above
  6 to 1.

The picture is original. It follows the style of the guide image; it does
not copy it.

## Rules for the text

- No JavaScript, ever. A feature that seems to need a script (a menu, a
  search, a chart) must work with HTML and the style sheet, or it does not
  go on the site.
- Each claim about the product must be true today. The board section shows
  what works, what is next and what is planned.
- A string literal above about 5 KB stops the native build. Keep each part
  of the style sheet and of the page in its own def.

To make the link preview picture again, open the built page in a browser of
1200 by 630, hide the note and the link of the first screen, and take a
screenshot.
