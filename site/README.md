# site

[aither.computer](https://aither.computer) is a static website. The homepage
walks through the local Iris example in the Rust CLI. Neither page needs
JavaScript, a cookie, an external font or a request to another site.

## Build and preview

Run the same command locally and in CI from the repository root:

```sh
sh site/build.sh
```

The build uses a shell and standard Unix tools. It inlines `style.css` and
`board.svg` in `index.html` and `404.html`, checks the pages, favicon and
response headers, then replaces `site/dist/`. Only the two pages,
`favicon.svg`, `og.png`, `robots.txt` and `_headers` go to the host.

For a local preview with Python 3:

```sh
python3 -m http.server --bind 127.0.0.1 --directory site/dist 8951
```

Open <http://127.0.0.1:8951/> and <http://127.0.0.1:8951/404.html> on
wide and narrow screens. This preview server does not apply Cloudflare’s
`_headers` or route missing addresses to the custom error page.

## Deploy

The assets-only Cloudflare Worker is `aither-computer`.
`cloudflare.config.ts` connects it to `aither.computer` and
`www.aither.computer`. With permission to publish and Cloudflare credentials,
run from the repository root:

```sh
cd site
npm ci
npm run deploy
```

This rebuilds the site and runs `cf deploy ./dist` with the pinned local
CLI. Do not use a global `cf`. After publishing, check the homepage and a
missing URL on the live site. Confirm the missing URL returns HTTP 404.

## No tracking

The build rejects scripts, event handlers, remote embeds and tracking
headers. The browser also enforces `Content-Security-Policy` from
`assets/_headers`: `default-src 'none'` with only inline styles and
same-origin images allowed. Keep these Cloudflare zone features **off** so
the proxy does not add requests, scripts or reporting headers:

| Setting | What it adds |
| --- | --- |
| Web Analytics (automatic install) | A script from `static.cloudflareinsights.com` |
| JavaScript Detections (bot settings) | An inline script and a hidden frame |
| Network Error Logging | `nel` and `report-to` headers |
| Speed Brain | A `speculation-rules` header and a request to `/cdn-cgi/speculation` |
| Email Address Obfuscation | A script on pages with an email address |

In a fresh browser session, check that the network panel shows only the
page and `favicon.svg` and that the site stores no cookies. Also inspect
the live response, including the proxy’s headers:

```sh
curl -fsS -A 'Mozilla/5.0 (Macintosh) Chrome/130' -D - https://aither.computer/ \
  | grep -iE '<script|^(content-security-policy|set-cookie|nel|report-to|reporting-endpoints|speculation-rules):'
```

Only the expected Content-Security-Policy header should match.

## Editing

- Describe only what a visitor can run today. Keep the commands, the Iris
  data and the prediction request in sync with the CLI.
- Keep the green field (`#109d52`), light circuit traces (`#62c98c`), heavy
  white titles and dashed monospace labels. Put body text on the deep
  green panels (`#0a6e39`) for contrast.
- Use HTML and CSS only. The board is an original SVG; keep all its
  references local. The chip mark is `assets/favicon.svg`.
- To refresh `assets/og.png`, open the built homepage at 1200 × 630 CSS
  pixels and 1× scale. Hide `.note` and `.more` in the browser’s style
  inspector and capture the viewport as a PNG.
