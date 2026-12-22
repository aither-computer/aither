#!/bin/sh
# Build from any working directory. Only publish files that passed the checks.
set -eu
cd "$(dirname "$0")"
export LC_ALL=C
out=$(mktemp -d ./dist.XXXXXX)
trap 'rm -rf "$out"' EXIT

# Keep the style sheet and board inline: the favicon is the only subrequest.
test -s style.css && test -s board.svg || exit 1
for page in index.html 404.html; do
  sed '
    /^<!-- style.css -->$/ {
      r style.css
      d
    }
    /^<!-- board.svg -->$/ {
      r board.svg
      d
    }
  ' "$page" > "$out/$page"
done
cp assets/favicon.svg assets/og.png assets/robots.txt assets/_headers "$out/"

# Catch active content (including multiline attributes), cookie/reporting
# directives and remote embeds. CSP is the browser-side backstop.
awk '
  BEGIN { RS = ">" }
  {
    text = tolower($0)
    gsub(/[[:space:]]+/, " ", text)
    if (text ~ /< *(script|iframe|object|embed|foreignobject|form|image)|javascript:|[ \/]on[a-z]+ *=/ ||
        text ~ /http-equiv|[ \/](src|srcset|ping) *=|@import|url\( *[^#]/ ||
        text ~ /<use / && text !~ /<use href="#/ ||
        text ~ /<link / && text !~ /<link rel="icon" href="\/favicon.svg"|<link rel="canonical" href="https:\/\/aither\.computer\/"/) {
      print FILENAME ": unsafe markup or external resource"
      exit 1
    }
  }
' "$out"/*.html "$out/favicon.svg" >&2

grep -Fqx "  Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" "$out/_headers"
if grep -iE '^[[:space:]]*(set-cookie|nel|report-to|reporting-endpoints|speculation-rules|link)[[:space:]]*:' "$out/_headers" >&2; then
  echo 'Tracking and preload headers are not allowed.' >&2
  exit 1
fi

rm -rf dist
mv "$out" dist
