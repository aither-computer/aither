# The page of aither.computer.
#
# The page is one HTML file with its style sheet inside. It has no script,
# no cookie and no request to an other site. The look follows the brand
# guide: a flat green field, light green line work of a circuit board, a
# heavy white sans-serif for titles and a monospace for labels.

import Base
import ./art.bend as A

# Style
# -----
#
# A string literal that is too large stops the native build, so the style
# sheet is in parts.

def Page.style.base() -> String:
  "
:root {
  --bg: #109d52; --deep: #0a6e39; --deeper: #085a2f; --trace: #62c98c;
  --lit: #d9ffe8; --tint: #b6f0cd; --ink: #ffffff; --soft: rgba(255, 255, 255, 0.86);
  --sans: 'Helvetica Neue', Helvetica, 'Arial Nova', Arial, 'Liberation Sans', sans-serif;
  --mono: ui-monospace, 'SF Mono', Menlo, Consolas, 'Liberation Mono', monospace;
}
* { box-sizing: border-box; }
html { background: var(--deep); -webkit-text-size-adjust: 100%; scroll-behavior: smooth; }
body { margin: 0; background: var(--deep); color: var(--ink); font: 400 18px/1.55 var(--sans); }
a { color: inherit; text-underline-offset: 3px; }
a:focus-visible { outline: 3px solid var(--ink); outline-offset: 3px; }
h1, h2, h3, p { margin: 0; }
.wrap { max-width: 1180px; margin: 0 auto; padding: 0 24px; }
.label { display: inline-block; font: 600 13px/1 var(--mono); letter-spacing: 0.18em; text-transform: uppercase; border: 1.5px dashed var(--trace); border-radius: 4px; padding: 9px 12px; }
.hero { position: relative; min-height: 100vh; min-height: 100svh; display: flex; flex-direction: column; justify-content: center; overflow: hidden; background: var(--bg); padding: 88px 6vw 96px; }
.board { position: absolute; inset: 0; width: 100%; height: 100%; stroke: var(--trace); stroke-width: 2; fill: none; stroke-linecap: round; stroke-linejoin: round; }
.board .via { fill: var(--bg); }
.board .cell { fill: var(--trace); stroke: none; opacity: 0.5; }
.board .core { stroke: var(--bg); stroke-width: 3; }
.board .bar { fill: var(--trace); stroke: none; opacity: 0.75; }
.board .hatch { fill: url(#hatch); stroke: none; }
.board .dots { fill: url(#dots); stroke: none; }
.board .dash { stroke-dasharray: 2 7; }
.board text { fill: var(--trace); stroke: none; font: 600 13px var(--mono); letter-spacing: 0.62em; }
.board pattern line { stroke: var(--trace); stroke-width: 2; }
.board pattern rect { fill: var(--trace); stroke: none; }
.lockup { position: relative; align-self: flex-start; background: var(--bg); border-radius: 10px; padding: 14px 22px 20px; margin-left: -22px; }
.lockup h1 { font: 800 clamp(96px, 15.5vw, 240px)/0.84 var(--sans); letter-spacing: -0.05em; margin: 24px 0 18px -0.04em; }
.lead { font: 700 clamp(24px, 3.3vw, 42px)/1.1 var(--sans); letter-spacing: -0.015em; max-width: 19ch; }
.note { position: relative; margin-top: 26px; max-width: 600px; background: var(--deep); border: 1.5px solid var(--trace); border-radius: 6px; padding: 16px 20px; color: var(--soft); }
.more { position: relative; display: inline-block; margin-top: 22px; font: 600 14px/1 var(--mono); letter-spacing: 0.14em; text-transform: uppercase; text-decoration: none; background: var(--deep); border: 1.5px solid var(--trace); border-radius: 4px; padding: 12px 14px; }
.hero .label { background: var(--deep); }
"

def Page.style.parts() -> String:
  "
section { padding: 96px 0; border-top: 1.5px solid rgba(98, 201, 140, 0.45); }
section h2 { font: 800 clamp(36px, 5.2vw, 68px)/0.98 var(--sans); letter-spacing: -0.035em; margin: 18px 0 14px; max-width: 16ch; }
section .intro { max-width: 62ch; color: var(--soft); margin-bottom: 44px; }
.grid { display: grid; gap: 34px 26px; grid-template-columns: repeat(auto-fit, minmax(250px, 1fr)); }
.chip { position: relative; border: 1.5px solid var(--trace); border-radius: 6px; padding: 24px 22px 22px; background: var(--deeper); }
.chip::before, .chip::after { content: ''; position: absolute; left: 20px; right: 20px; height: 8px; background: repeating-linear-gradient(90deg, var(--trace) 0 3px, transparent 3px 20px); }
.chip::before { top: -10px; }
.chip::after { bottom: -10px; }
.chip h3 { font: 800 27px/1.05 var(--sans); letter-spacing: -0.02em; margin-bottom: 10px; }
.chip p { color: var(--soft); font-size: 16.5px; line-height: 1.5; }
.units { display: grid; gap: 14px; grid-template-columns: repeat(auto-fill, minmax(200px, 1fr)); }
.unit { border: 1.5px solid rgba(98, 201, 140, 0.55); border-radius: 5px; padding: 14px 14px 13px; background: var(--deeper); }
.unit b { display: flex; align-items: center; gap: 9px; font: 700 15px/1 var(--mono); letter-spacing: 0.08em; text-transform: uppercase; }
.unit span { display: block; margin-top: 9px; font-size: 14.5px; line-height: 1.4; color: var(--soft); }
.led { flex: none; width: 10px; height: 10px; border-radius: 50%; border: 1.5px solid var(--trace); }
.on .led { background: var(--lit); border-color: var(--lit); box-shadow: 0 0 0 3px rgba(217, 255, 232, 0.25); }
.next .led { background: var(--trace); }
.on { border-color: var(--lit); }
.key { display: flex; flex-wrap: wrap; gap: 22px; margin: 0 0 26px; font: 600 12.5px/1 var(--mono); letter-spacing: 0.14em; text-transform: uppercase; color: var(--soft); }
.key span { display: inline-flex; align-items: center; gap: 8px; }
.group { font: 600 12.5px/1 var(--mono); letter-spacing: 0.2em; text-transform: uppercase; color: var(--tint); margin: 34px 0 14px; }
.group:first-of-type { margin-top: 0; }
"

def Page.style.rest() -> String:
  "
.screen { background: #06401f; border: 1.5px solid var(--trace); border-radius: 6px; padding: 22px 24px; overflow-x: auto; font: 14.5px/1.6 var(--mono); color: #e9fff1; margin: 0; }
.screen i { font-style: normal; color: var(--tint); }
.screen b { color: var(--lit); font-weight: 700; }
.two { display: grid; gap: 34px; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); align-items: start; }
.two p { color: var(--soft); margin-bottom: 14px; max-width: 54ch; }
.steps { list-style: none; margin: 0; padding: 0; display: grid; gap: 0; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); counter-reset: step; }
.steps li { position: relative; padding: 34px 22px 0 0; border-top: 2px solid var(--trace); counter-increment: step; }
.steps li::before { content: ''; position: absolute; top: -8px; left: 0; width: 14px; height: 14px; border-radius: 50%; background: var(--deep); border: 2px solid var(--trace); }
.steps li:first-child::before { background: var(--lit); border-color: var(--lit); }
.steps b { display: block; font: 600 12.5px/1 var(--mono); letter-spacing: 0.18em; text-transform: uppercase; color: var(--tint); margin-bottom: 10px; }
.steps b::before { content: '0' counter(step) ' / '; }
.steps h3 { font: 800 26px/1.05 var(--sans); letter-spacing: -0.02em; margin-bottom: 9px; }
.steps p { color: var(--soft); font-size: 16px; line-height: 1.5; max-width: 30ch; }
footer { border-top: 1.5px solid rgba(98, 201, 140, 0.45); padding: 40px 0 56px; font: 13px/1.7 var(--mono); letter-spacing: 0.04em; color: var(--soft); }
footer .row { display: flex; flex-wrap: wrap; gap: 14px 40px; justify-content: space-between; }
footer strong { color: var(--ink); font: 800 22px/1 var(--sans); letter-spacing: -0.03em; }
@media (max-width: 640px) {
  body { font-size: 17px; }
  .hero { padding: 72px 20px 80px; }
  .lockup { padding: 14px 14px 18px; margin-left: -14px; }
  section { padding: 68px 0; }
  .wrap { padding: 0 20px; }
}
@media (prefers-reduced-motion: reduce) { html { scroll-behavior: auto; } }
"

def Page.style() -> String:
  Page.style.base() ++ Page.style.parts() ++ Page.style.rest()

# Parts of the page
# -----------------

def Page.chip(title: String, text: String) -> String:
  "<div class=\"chip\"><h3>" ++ title ++ "</h3><p>" ++ text ++ "</p></div>\n"

# One package on the board. state: on (works), next, or off (planned).
def Page.unit(state: String, name: String, text: String) -> String:
  "<div class=\"unit " ++ state ++ "\"><b><i class=\"led\"></i>" ++ name ++
  "</b><span>" ++ text ++ "</span></div>\n"

def Page.step(label: String, title: String, text: String) -> String:
  "<li><b>" ++ label ++ "</b><h3>" ++ title ++ "</h3><p>" ++ text ++ "</p></li>\n"

def Page.hero() -> String:
  "<header class=\"hero\">\n" ++ A.Art.board() ++ "
<div class=\"lockup\">
<span class=\"label\">In development</span>
<h1>aither</h1>
<p class=\"lead\">The data and machine learning platform that you own.</p>
</div>
<p class=\"note\">One system for data engineering and machine learning: tables, pipelines, notebooks, training and serving. You run it on your own servers. It is written from the ground up in Bend, a language that proves its code and runs it in parallel.</p>
<div><a class=\"more\" href=\"#principles\">Read the principles</a></div>
</header>
"

def Page.principles() -> String:
  "<section id=\"principles\"><div class=\"wrap\">
<span class=\"label\">Principles</span>
<h2>Four rules decide the design.</h2>
<p class=\"intro\">Most data platforms are a service that you rent, made of many separate tools. aither starts from the opposite side.</p>
<div class=\"grid\">
" ++
  Page.chip("Yours.", "You run aither on your own machines, in any cloud or in none. Your data stays in open formats on your disks. aither sends no telemetry.") ++
  Page.chip("One system.", "Storage, queries, pipelines, notebooks, training and serving are parts of one program in one language. There is no stack of separate tools to assemble and to operate.") ++
  Page.chip("Proved.", "Each package states laws about its behavior, and a checker verifies the proof of each law. A change that breaks a law fails the check.") ++
  Page.chip("Parallel.", "Bend runs pure code on all cores, and on the GPU, with no locks and no threads in the program. The first parallel algorithm in aither, the matrix product, is proved equal to its sequential form.") ++
  "</div>
</div></section>
"

def Page.board.now() -> String:
  "<p class=\"group\">Works today</p>
<div class=\"units\">
" ++
  Page.unit("on", "notebook", "A notebook server, like Jupyter, for Bend code and markdown. Many notebooks in one workspace.") ++
  Page.unit("on", "tensor", "Arrays with a shape, and linear algebra. The matrix product runs on all cores: 5 times faster on a 10-core laptop.") ++
  Page.unit("on", "frame", "Tables with typed columns, from CSV files.") ++
  Page.unit("on", "learn", "A classifier, trained by gradient descent, with a seeded split and accuracy.") ++
  Page.unit("on", "track", "Records of experiments: parameters, metrics and the model, in files that a person can read.") ++
  Page.unit("on", "serve", "Predictions from a recorded model over HTTP: the class, its name and the probabilities.") ++
  Page.unit("on", "pg", "A PostgreSQL client: login with SCRAM, queries, parameters. The first connector.") ++
  Page.unit("on", "console", "A first dashboard of a cluster: its machines, its packages and the notebook.") ++
  Page.unit("on", "iris", "One notebook from a CSV file to a served model: load, train, record, serve. Run all.") ++
  "</div>
<p class=\"group\">Next</p>
<div class=\"units\">
" ++
  Page.unit("next", "core", "Bytes, 64-bit integers, and a library of lemmas for the proofs of every package. The first 50 lemmas are proved.") ++
  Page.unit("next", "meta", "Jobs, runs and the catalog behind one interface, in PostgreSQL first.") ++
  Page.unit("next", "sched", "Jobs and tasks with retries, timeouts and logs that stay.") ++
  Page.unit("next", "cli", "One command-line tool: run a job, watch it, read its logs.") ++
  "</div>
"

def Page.board.plan() -> String:
  "<p class=\"group\">Planned</p>
<div class=\"units\">
" ++
  Page.unit("off", "store", "Storage for objects on your disks, with copies on more than one machine.") ++
  Page.unit("off", "table", "Tables with atomic commits, a history and a schema.") ++
  Page.unit("off", "sql", "A query engine for the tables.") ++
  Page.unit("off", "pipeline", "Steps with types, a schedule, and results that are reused when nothing changed.") ++
  Page.unit("off", "cluster", "Machines that agree on one state and share the work.") ++
  Page.unit("off", "catalog", "Names, permissions, lineage and an audit record for all data and models.") ++
  Page.unit("off", "train", "Training jobs on many machines and GPUs.") ++
  Page.unit("off", "pgb", "PostgreSQL, rewritten in Bend: the same protocol, with proofs.") ++
  "</div>
"

def Page.board() -> String:
  "<section id=\"board\"><div class=\"wrap\">
<span class=\"label\">The board</span>
<h2>One board. Each package is a part.</h2>
<p class=\"intro\">aither is early. This is the true state of each part.</p>
<div class=\"key\"><span class=\"on\"><i class=\"led\"></i>Works</span><span class=\"next\"><i class=\"led\"></i>Next</span><span><i class=\"led\"></i>Planned</span></div>
" ++ Page.board.now() ++ Page.board.plan() ++ "</div></section>
"

def Page.proof() -> String:
  "<section id=\"proof\"><div class=\"wrap\">
<span class=\"label\">Proof</span>
<h2>A test shows one case. A law covers all of them.</h2>
<div class=\"two\">
<div>
<p>This law is in the tensor package. It states that the matrix product that runs in parallel gives the same result as the product that runs in sequence, for all matrices and for each depth of the division.</p>
<p>The checker of Bend accepts the proof. A second, small kernel with a proof of its own in Lean checks it again.</p>
<p>Ten packages state 87 laws. The import checker adds three more. All 90 are proved.</p>
</div>
<pre class=\"screen\"><i># tensor/LAWS.bend</i>
law par_is_seq:
  for +depth: Nat
  for +rows: List&lt;&amp;2, List&lt;&amp;2, F32&gt;&gt;
  for +cols: List&lt;&amp;2, List&lt;&amp;2, F32&gt;&gt;
  {T.Mat.par(depth, rows, cols) == T.Mat.seq(rows, cols) : List&lt;&amp;2, List&lt;&amp;2, F32&gt;&gt;}

<i>$ bend PROOF.bend --verdict</i>
<b>ALL PROOFS CHECK</b></pre>
</div>
</div></section>
"

def Page.sequence() -> String:
  "<section id=\"sequence\"><div class=\"wrap\">
<span class=\"label\">Sequence</span>
<h2>The order of the work.</h2>
<p class=\"intro\">Each step gives a system that you can run. The next step makes it larger.</p>
<ol class=\"steps\">
" ++
  Page.step("One machine", "A full path", "Data to a served model in one notebook: tables, training, records and serving on one server.") ++
  Page.step("Many machines", "A cluster", "Servers that you own agree on one state, keep copies of the data, and share pipelines and training jobs.") ++
  Page.step("Data at scale", "A lakehouse", "Tables with a history, a SQL engine, streams, connectors, and governance of all data.") ++
  Page.step("The platform", "Depth", "Training on GPUs, tuning, features, vector search, and the tools that a company needs to operate it.") ++
  "</ol>
</div></section>
"

def Page.footer() -> String:
  "<footer><div class=\"wrap\"><div class=\"row\">
<div><strong>aither</strong><br>&copy; 2026 aither.computer</div>
<div>No cookies. No trackers. No requests to other sites.<br>A Bend program generates this page.</div>
</div></div></footer>
"

def Page.head() -> String:
  "<!doctype html>
<html lang=\"en\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>aither - the data and machine learning platform that you own</title>
<meta name=\"description\" content=\"aither is one system for data engineering and machine learning. You run it on your own servers. It sends no telemetry. It is written in Bend, with proofs.\">
<meta name=\"theme-color\" content=\"#109d52\">
<meta property=\"og:title\" content=\"aither\">
<meta property=\"og:description\" content=\"The data and machine learning platform that you own. Self-hosted. No telemetry. Written in Bend, with proofs.\">
<meta property=\"og:type\" content=\"website\">
<meta property=\"og:url\" content=\"https://aither.computer/\">
<meta property=\"og:image\" content=\"https://aither.computer/og.png\">
<meta name=\"twitter:card\" content=\"summary_large_image\">
<link rel=\"icon\" href=\"/favicon.svg\" type=\"image/svg+xml\">
<link rel=\"canonical\" href=\"https://aither.computer/\">
<style>"

# The whole page.
def Page.html() -> String:
  Page.head() ++ Page.style() ++ "</style>
</head>
<body>
" ++ Page.hero() ++ "<main>
" ++ Page.principles() ++ Page.board() ++ Page.proof() ++ Page.sequence() ++
  "</main>
" ++ Page.footer() ++ "</body>
</html>
"

# The rules that the host sends with each response. The page has no script,
# so the policy allows none.
def Page.headers() -> String:
  "/*
  Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'
  X-Content-Type-Options: nosniff
  Referrer-Policy: no-referrer
  Permissions-Policy: interest-cohort=(), camera=(), microphone=(), geolocation=()
  X-Frame-Options: DENY
"

# The page for an address that does not exist.
def Page.lost() -> String:
  "<!doctype html>
<html lang=\"en\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>Not found - aither</title>
<meta name=\"robots\" content=\"noindex\">
<link rel=\"icon\" href=\"/favicon.svg\" type=\"image/svg+xml\">
<style>" ++ Page.style.base() ++ "</style>
</head>
<body>
<header class=\"hero\">
<div class=\"lockup\">
<span class=\"label\">Error 404</span>
<h1>404</h1>
<p class=\"lead\">This address does not exist.</p>
</div>
<div><a class=\"more\" href=\"/\">Go to the first page</a></div>
</header>
</body>
</html>
"

def Page.robots() -> String:
  "User-agent: *
Allow: /
"
