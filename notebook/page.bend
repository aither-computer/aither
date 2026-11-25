# The notebook as a web page: HTML, markdown, and the look and the
# behavior of the page.

import Base
import ./notebook.bend as N
import ./program.bend as P

# HTML
# ----

def Html.chr(+c: Char) -> String:
  Bool.pick(String, Char.is_eq(c, '<'), "&lt;",
    Bool.pick(String, Char.is_eq(c, '>'), "&gt;",
      Bool.pick(String, Char.is_eq(c, '&'), "&amp;",
        Bool.pick(String, Char.is_eq(c, '"'), "&quot;", SCon{c, SNil{}}))))

# The text s as HTML that shows it.
def Html.esc(s: String) -> String:
  match s:
    case SNil{}:
      SNil{}
    case SCon{h, t}:
      Html.chr(h) ++ Html.esc(t)

# Markdown
# --------
#
# A small part of markdown: headings, lists, code blocks and paragraphs,
# with code, bold and italic text in a line.

type Tok is Data:
  Tick{}
  Star{}
  Lit{c: Char}

def Md.tok(+c: Char) -> Tok:
  Bool.pick(Tok, Char.is_eq(c, '`'), Tick{},
    Bool.pick(Tok, Char.is_eq(c, '*'), Star{}, Lit{c}))

def Md.toks(s: String) -> List<&2, Tok>:
  match s:
    case SNil{}:
      Nil{}
    case SCon{h, t}:
      Md.tok(h) <> Md.toks(t)

def Md.close(bold: Bool, em: Bool) -> String:
  Bool.pick(String, em, "</em>", "") ++ Bool.pick(String, bold, "</strong>", "")

def Md.spans(ts: List<&2, Tok>, code: Bool, +bold: Bool, +em: Bool) -> String:
  match ts code:
    case Nil{} False{}:
      Md.close(bold, em)
    case Nil{} True{}:
      "</code>" ++ Md.close(bold, em)
    case Tick{} <> t True{}:
      "</code>" ++ Md.spans(t, False{}, bold, em)
    case Star{} <> t True{}:
      "*" ++ Md.spans(t, True{}, bold, em)
    case Tick{} <> t False{}:
      "<code>" ++ Md.spans(t, True{}, bold, em)
    case Star{} <> Star{} <> t False{}:
      Bool.pick(String, bold, "</strong>", "<strong>") ++
        Md.spans(t, False{}, Bool.not(bold), em)
    case Star{} <> t False{}:
      Bool.pick(String, em, "</em>", "<em>") ++
        Md.spans(t, False{}, bold, Bool.not(em))
    case Lit{c} <> t code:
      Html.chr(c) ++ Md.spans(t, code, bold, em)

# One line of markdown text as HTML.
def Md.inline(s: String) -> String:
  Md.spans(Md.toks(s), False{}, False{}, False{})

type Block is Data:
  Head{level: Nat, text: String}
  Item{text: String}
  Fence{}
  Blank{}
  Para{text: String}

type Row is Data:
  Row{raw: String, kind: Block}

# Where the writer is between two lines.
type At is Data:
  Top{}
  InPara{}
  InList{}
  InCode{}

def Md.hashes.inc(r: Nat & String) -> Nat & String:
  (n, s) = r
  (1n+n, s)

def Md.hashes(s: String) -> Nat & String:
  match s:
    case SNil{}:
      (0n, SNil{})
    case SCon{+h, +t}:
      Bool.pick(Unit -> Nat & String, Char.is_eq(h, '#'),
        u => Md.hashes.inc(Md.hashes(t)),
        u => (0n, SCon{h, t}))(Unit{})

def Md.block.item(line: String, hit: Maybe<&2, String>) -> Block:
  match hit:
    case None{}:
      Para{String.trim(line)}
    case Some{rest}:
      Item{rest}

def Md.block.head(+line: String, +n: Nat, +rest: String) -> Block:
  Bool.pick(Unit -> Block,
    Bool.and(Bool.and(Nat.is_gt(n, 0n), Nat.is_lt(n, 7n)),
      String.starts_with(rest, " ")),
    u => Head{n, String.trim(rest)},
    u => Md.block.item(line, Maybe.or(&2, String, N.Text.cut("- ", line),
      N.Text.cut("* ", line))))(Unit{})

def Md.block.hash(+line: String, r: Nat & String) -> Block:
  (n, rest) = r
  Md.block.head(line, n, rest)

def Md.block.fence(+line: String, hit: Maybe<&2, String>) -> Block:
  match hit:
    case Some{rest}:
      Fence{}
    case None{}:
      Bool.pick(Unit -> Block, N.Text.blank(line),
        u => Blank{},
        u => Md.block.hash(line, Md.hashes(line)))(Unit{})

def Md.block(+line: String) -> Block:
  Md.block.fence(line, N.Text.cut("```", String.trim_start(line)))

def Md.rows(lines: List<&2, String>) -> List<&2, Row>:
  match lines:
    case Nil{}:
      Nil{}
    case +h <> t:
      Row{h, Md.block(h)} <> Md.rows(t)

def Md.shut(at: At) -> String:
  match at:
    case Top{}:
      ""
    case InPara{}:
      "</p>\n"
    case InList{}:
      "</ul>\n"
    case InCode{}:
      "</code></pre>\n"

def Md.item(at: At) -> String:
  match at:
    case InList{}:
      ""
    case other:
      Md.shut(other) ++ "<ul>\n"

def Md.para(at: At) -> String:
  match at:
    case InPara{}:
      "\n"
    case other:
      Md.shut(other) ++ "<p>"

def Md.head(+level: Nat, text: String) -> String:
  "<h" ++ Nat.show(level) ++ ">" ++ Md.inline(text) ++ "</h" ++
    Nat.show(level) ++ ">\n"

def Md.write(rows: List<&2, Row>, at: At) -> String:
  match rows at:
    case Nil{} at:
      Md.shut(at)
    case Row{raw, Fence{}} <> t InCode{}:
      "</code></pre>\n" ++ Md.write(t, Top{})
    case Row{raw, kind} <> t InCode{}:
      Html.esc(raw) ++ "\n" ++ Md.write(t, InCode{})
    case Row{raw, Fence{}} <> t at:
      Md.shut(at) ++ "<pre><code>" ++ Md.write(t, InCode{})
    case Row{raw, Blank{}} <> t at:
      Md.shut(at) ++ Md.write(t, Top{})
    case Row{raw, Head{level, text}} <> t at:
      Md.shut(at) ++ Md.head(level, text) ++ Md.write(t, Top{})
    case Row{raw, Item{text}} <> t at:
      Md.item(at) ++ "<li>" ++ Md.inline(text) ++ "</li>\n" ++
        Md.write(t, InList{})
    case Row{raw, Para{text}} <> t at:
      Md.para(at) ++ Md.inline(text) ++ Md.write(t, InPara{})

# The lines of a text cell as HTML.
def Md.render(lines: List<&2, String>) -> String:
  Md.write(Md.rows(lines), Top{})

# Cells
# -----

def Page.mode(mode: N.Mode) -> String:
  match mode:
    case N.Code{}:
      "code"
    case N.Text{}:
      "text"

def Page.view(mode: N.Mode, +src: List<&2, String>) -> String:
  match mode:
    case N.Code{}:
      ""
    case N.Text{}:
      Md.render(src)

# One cell. edit: a text cell shows its source, not its markdown.
def Page.cell(cell: N.Cell, edit: Bool) -> String:
  match cell:
    case N.Cell{+mode, +src}:
      "<section class=\"cell " ++ Page.mode(mode) ++
      Bool.pick(String, edit, " edit", "") ++ "\" data-mode=\"" ++
      Page.mode(mode) ++ "\">
<div class=\"side\"><button class=\"run\" data-do=\"run\" title=\"Run (Shift+Enter)\">&#9654;</button></div>
<div class=\"main\">
<textarea class=\"src\" spellcheck=\"false\" autocapitalize=\"off\" autocomplete=\"off\" rows=\"1\">
" ++ Html.esc(String.join(src, "\n")) ++ "</textarea>
<div class=\"view\" title=\"Double-click to edit\">" ++ Page.view(mode, src) ++ "</div>
<div class=\"out\"></div>
</div>
<div class=\"ops\"><button data-do=\"up\" title=\"Move up\">&uarr;</button><button data-do=\"down\" title=\"Move down\">&darr;</button><button data-do=\"add-code\" title=\"Add a code cell below\">+ code</button><button data-do=\"add-text\" title=\"Add a text cell below\">+ text</button><button data-do=\"del\" title=\"Delete the cell\">&times;</button></div>
</section>
"

def Page.cells.seq(cells: List<&2, N.Cell>) -> String:
  match cells:
    case Nil{}:
      ""
    case h <> t:
      Page.cell(h, False{}) ++ Page.cells.seq(t)

# The two halves of the list render at the same time, to the given depth.
def Page.cells.par(+depth: Nat, +cells: List<&2, N.Cell>) -> String:
  match depth:
    case 0n:
      Page.cells.seq(cells)
    case 1n+p:
      +half = Nat.div(List.length(&2, N.Cell, cells), 2n)
      a b = Page.cells.par(p, List.take(&2, N.Cell, cells, half)) Page.cells.par(p, List.drop(&2, N.Cell, cells, half))
      a ++ b

# All cells of the notebook as HTML.
def Page.cells(cells: List<&2, N.Cell>) -> String:
  Page.cells.par(3n, cells)

# The report of a run
# -------------------

def Page.where(spot: Maybe<&2, P.Spot>) -> String:
  match spot:
    case None{}:
      ""
    case Some{P.Spot{+cell, +line}}:
      "<button class=\"where\" data-do=\"goto\" data-cell=\"" ++ Nat.show(cell) ++
      "\" data-line=\"" ++ Nat.show(line) ++ "\">cell " ++ Nat.show(cell) ++
      ", line " ++ Nat.show(line) ++ "</button>"

def Page.pre(class: String, +text: String) -> String:
  Bool.pick(Unit -> String, String.is_empty(text),
    u => "",
    u => "<pre class=\"" ++ class ++ "\">" ++ Html.esc(text) ++ "</pre>")(Unit{})

# The report of a run as HTML. ms: the time of the run.
def Page.report(report: P.Report, ms: Nat) -> String:
  match report:
    case P.Report{+ok, spot, +out, +err}:
      "<div class=\"res " ++ Bool.pick(String, ok, "ok", "fail") ++ "\">" ++
      "<div class=\"bar\"><span class=\"state\">" ++
      Bool.pick(String, ok, "ok", "error") ++ "</span>" ++ Page.where(spot) ++
      "<span class=\"time\">" ++ Nat.show(ms) ++ " ms</span></div>" ++
      Page.pre("stdout", out) ++ Page.pre("stderr", err) ++
      Bool.pick(String,
        Bool.and(String.is_empty(out), String.is_empty(err)),
        "<pre class=\"none\">(no output)</pre>", "") ++ "</div>"

# A report for a run that did not start or did not stop.
def Page.failure(text: String) -> String:
  "<div class=\"res fail\"><div class=\"bar\"><span class=\"state\">error</span></div>" ++
  "<pre class=\"stderr\">" ++ Html.esc(text) ++ "</pre></div>"

# The page
# --------

# The style is in parts for the same reason as the script below.
def Page.style.p1() -> String:
  "
:root {
  --bg: #f4f2ec; --panel: #fffefa; --ink: #26221d; --dim: #8c8477;
  --line: #dcd6c8; --accent: #b4552d; --ok: #2e7d4f; --bad: #b3261e;
  --badbg: #fbeceb; --mono: ui-monospace, 'SF Mono', Menlo, Consolas, monospace;
  --sans: system-ui, -apple-system, 'Segoe UI', sans-serif;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #15171c; --panel: #1c1f26; --ink: #e7e3da; --dim: #858a94;
    --line: #2d313a; --accent: #e58a5c; --ok: #6fcf97; --bad: #ff8a80;
    --badbg: #2a1c1d;
  }
}
* { box-sizing: border-box; }
html { color-scheme: light dark; }
body { margin: 0; background: var(--bg); color: var(--ink); font: 15px/1.55 var(--sans); }
button { font: inherit; color: inherit; background: none; border: 1px solid var(--line); border-radius: 4px; padding: 2px 9px; cursor: pointer; }
button:hover { border-color: var(--accent); color: var(--accent); }
header { position: sticky; top: 0; z-index: 2; display: flex; flex-wrap: wrap; align-items: center; gap: 12px; padding: 9px 20px; background: var(--bg); border-bottom: 1px solid var(--line); }
header h1 { margin: 0; font: 600 15px var(--mono); letter-spacing: 0.02em; }
header h1 i { font-style: normal; color: var(--accent); }
#name { font: 13px var(--mono); color: var(--dim); }
#state { font: 12px var(--mono); color: var(--dim); margin-left: auto; }
main { max-width: 940px; margin: 0 auto; padding: 22px 16px 45vh; counter-reset: cell; }
.cell { counter-increment: cell; display: grid; grid-template-columns: 46px minmax(0, 1fr); gap: 0 8px; margin: 0 0 12px; position: relative; }
.side { text-align: right; padding-top: 7px; font: 12px var(--mono); color: var(--dim); }
.side::after { content: '[' counter(cell) ']'; display: block; margin-top: 4px; }
.run { padding: 0 6px; font-size: 11px; line-height: 20px; }
.text .run { visibility: hidden; }
.busy .run { color: var(--accent); border-color: var(--accent); animation: pulse 0.9s linear infinite; }
@keyframes pulse { 50% { opacity: 0.3; } }
.ops { position: absolute; right: 6px; top: -11px; display: none; gap: 3px; background: var(--bg); padding: 0 4px; font-size: 12px; }
.cell:hover .ops, .cell:focus-within .ops { display: flex; }
.ops button { background: var(--panel); padding: 0 7px; }
"

def Page.style.p2() -> String:
  ".src { display: block; width: 100%; resize: none; overflow: hidden; min-height: 38px; padding: 8px 12px; border: 1px solid var(--line); border-radius: 5px; background: var(--panel); color: var(--ink); font: 13.5px/1.5 var(--mono); tab-size: 2; white-space: pre; overflow-x: auto; outline: none; }
.src:focus { border-color: var(--accent); }
.text .src { display: none; white-space: pre-wrap; }
.text.edit .src { display: block; }
.text.edit .view { display: none; }
.view { padding: 2px 12px; min-height: 26px; overflow-wrap: break-word; }
.code .view { display: none; }
.view:empty::before { content: 'Empty text cell. Double-click to edit.'; color: var(--dim); }
.view h1, .view h2, .view h3, .view h4 { margin: 10px 0 6px; line-height: 1.25; }
.view h1 { font-size: 26px; } .view h2 { font-size: 21px; } .view h3 { font-size: 17px; }
.view p, .view ul, .view pre { margin: 6px 0; }
.view code, .view pre { font: 13px var(--mono); background: var(--panel); border: 1px solid var(--line); border-radius: 4px; }
.view code { padding: 1px 4px; }
.view pre { padding: 8px 12px; overflow-x: auto; }
.view pre code { border: 0; padding: 0; background: none; }
.out:empty { display: none; }
.res { margin-top: 5px; border-left: 3px solid var(--ok); padding: 2px 0 2px 11px; }
.res.fail { border-left-color: var(--bad); }
.bar { display: flex; align-items: center; gap: 10px; font: 12px var(--mono); color: var(--dim); }
.state { color: var(--ok); font-weight: 600; }
.fail .state { color: var(--bad); }
.where { font-size: 12px; padding: 0 7px; }
.time { margin-left: auto; }
.res pre { margin: 4px 0 2px; font: 13px/1.5 var(--mono); white-space: pre-wrap; overflow-wrap: anywhere; }
.res .stderr { color: var(--bad); background: var(--badbg); padding: 7px 10px; border-radius: 4px; white-space: pre; overflow-x: auto; }
.res .none { color: var(--dim); }
@media (max-width: 600px) {
  .cell { grid-template-columns: 34px minmax(0, 1fr); }
  header { padding: 8px 12px; }
}
"

def Page.style() -> String:
  Page.style.p1() ++ Page.style.p2()

# A string literal that is too large stops the build, so the script is in
# parts.
def Page.script.p1() -> String:
  "
const NL = String.fromCharCode(10);
const BS = String.fromCharCode(92);
let TOKEN = document.body.dataset.token;
const box = document.getElementById('cells');
const state = document.getElementById('state');
const all = () => Array.from(box.children);
const src = (c) => c.querySelector('.src');

function fit(t) { t.style.height = 'auto'; t.style.height = (t.scrollHeight + 2) + 'px'; }
function fitAll() { all().forEach((c) => fit(src(c))); }
function say(text) { state.textContent = text; }

// The notebook as text, in the same format as the file.
function text() {
  return all().map((c) => {
    const lines = src(c).value.split(NL);
    if (c.dataset.mode === 'text')
      return '# %% [markdown]' + NL + lines.map((l) => l ? (l[0] === '%' ? '#' + BS : '# ') + l : '#').join(NL);
    return '# %%' + NL + lines.join(NL);
  }).join(NL + NL) + NL;
}

// The server makes a new token at each start. A page from before that
// start has the old token. It asks for the new address and keeps its cells.
function renew() {
  const a = prompt('The server started again, so this page has an old token.' + NL +
    'Paste the new address that the server printed:');
  if (!a) return false;
  TOKEN = a.includes('token=') ? a.split('token=')[1].split('&')[0].trim() : a.trim();
  history.replaceState(null, '', '/?token=' + TOKEN);
  return true;
}

async function post(path, body, again) {
  const sep = path.includes('?') ? '&' : '?';
  const used = TOKEN;
  let r;
  try { r = await fetch(path + sep + 'token=' + used, { method: 'POST', body }); }
  catch (e) { throw new Error('The server does not answer. Start it again.'); }
  const t = await r.text();
  if (r.status === 403 && !again && (TOKEN !== used || renew())) return post(path, body, true);
  if (!r.ok) throw new Error(t || r.statusText);
  return t;
}

// A code cell with a line that starts a cell is two cells. The server
// makes the cells again from the text.
async function settle() {
  const mark = (c) => c.dataset.mode === 'code' && src(c).value.split(NL).some((l) => l.startsWith('# %%'));
  if (!all().some(mark)) return;
  box.innerHTML = await post('/cells', text());
  fitAll();
}

"

def Page.script.p2() -> String:
  "async function run(c) {
  if (c.dataset.mode === 'text') return show(c);
  const k = all().indexOf(c);
  await settle();
  c = all()[k];
  const out = c.querySelector('.out');
  c.classList.add('busy');
  try { out.innerHTML = await post('/run?cell=' + k, text()); }
  catch (e) { out.textContent = String(e); }
  c.classList.remove('busy');
}

async function show(c) {
  try {
    c.querySelector('.view').innerHTML = await post('/markdown', src(c).value);
    c.classList.remove('edit');
  } catch (e) { say(String(e)); }
}

function edit(c) {
  c.classList.add('edit');
  fit(src(c));
  src(c).focus();
}

function add(after, kind) {
  const c = document.getElementById('new-' + kind).content.firstElementChild.cloneNode(true);
  if (after) after.after(c); else box.append(c);
  fit(src(c));
  src(c).focus();
  say('edited');
  return c;
}

async function save() {
  try {
    await settle();
    await post('/save', text());
    say('saved ' + new Date().toLocaleTimeString());
  } catch (e) { say('not saved: ' + e.message); }
}

async function runAll() {
  await settle();
  say('running');
  await Promise.all(all().filter((c) => c.dataset.mode === 'code').map(run));
  say('ran all cells');
}

// Puts the cursor on a line of a cell: the place of an error.
function goto(cell, line) {
  const c = all()[cell - 1];
  if (!c) return;
  if (c.dataset.mode === 'text') c.classList.add('edit');
  const t = src(c);
  const lines = t.value.split(NL);
  let a = 0;
  for (let i = 0; i < line - 1 && i < lines.length; i++) a += lines[i].length + 1;
  t.focus();
  t.setSelectionRange(a, a + (lines[line - 1] || '').length);
}

"

def Page.script.p3() -> String:
  "const acts = {
  'run': (c) => run(c),
  'up': (c) => { if (c.previousElementSibling) c.previousElementSibling.before(c); say('edited'); },
  'down': (c) => { if (c.nextElementSibling) c.nextElementSibling.after(c); say('edited'); },
  'add-code': (c) => add(c, 'code'),
  'add-text': (c) => add(c, 'text'),
  'del': (c) => { c.remove(); if (!all().length) add(null, 'code'); say('edited'); },
  'run-all': () => runAll(),
  'save': () => save(),
  'goto': (c, b) => goto(Number(b.dataset.cell), Number(b.dataset.line)),
};

document.addEventListener('click', (e) => {
  const b = e.target.closest('[data-do]');
  if (b) acts[b.dataset.do](b.closest('.cell'), b);
});

box.addEventListener('dblclick', (e) => {
  const v = e.target.closest('.view');
  if (v) edit(v.closest('.cell'));
});

box.addEventListener('input', (e) => {
  if (e.target.matches('.src')) { fit(e.target); say('edited'); }
});

function insert(t, s) {
  t.setRangeText(s, t.selectionStart, t.selectionEnd, 'end');
  t.dispatchEvent(new Event('input', { bubbles: true }));
}

"

def Page.script.p4() -> String:
  "box.addEventListener('keydown', (e) => {
  const t = e.target;
  if (!t.matches('.src')) return;
  const c = t.closest('.cell');
  if (e.key === 'Enter' && (e.shiftKey || e.ctrlKey || e.metaKey)) {
    e.preventDefault();
    run(c);
    if (e.shiftKey) {
      const next = c.nextElementSibling || add(c, 'code');
      if (next.dataset.mode === 'code' || next.classList.contains('edit')) src(next).focus();
    }
  } else if (e.key === 'Enter') {
    e.preventDefault();
    const line = t.value.slice(0, t.selectionStart).split(NL).pop();
    const pad = line.length - line.trimStart().length;
    insert(t, NL + ' '.repeat(pad + (line.trimEnd().endsWith(':') ? 2 : 0)));
  } else if (e.key === 'Tab' && !e.shiftKey) {
    e.preventDefault();
    insert(t, '  ');
  }
});

document.addEventListener('keydown', (e) => {
  if ((e.ctrlKey || e.metaKey) && e.key === 's') { e.preventDefault(); save(); }
});

window.addEventListener('resize', fitAll);
fitAll();
"

def Page.script() -> String:
  Page.script.p1() ++
  Page.script.p2() ++
  Page.script.p3() ++
  Page.script.p4()

# The page of the notebook. token: the page sends it with each request.
def Page.html(token: String, +name: String, cells: List<&2, N.Cell>) -> String:
  "<!doctype html>
<html lang=\"en\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>" ++ Html.esc(name) ++ " - Aither Notebook</title>
<style>" ++ Page.style() ++ "</style>
</head>
<body data-token=\"" ++ Html.esc(token) ++ "\">
<header>
<h1>aither<i>/</i>notebook</h1>
<span id=\"name\">" ++ Html.esc(name) ++ "</span>
<button data-do=\"run-all\" title=\"Run all code cells\">Run all</button>
<button data-do=\"save\" title=\"Save (Ctrl+S)\">Save</button>
<span id=\"state\"></span>
</header>
<main id=\"cells\">
" ++ Page.cells(cells) ++ "</main>
<template id=\"new-code\">" ++ Page.cell(N.Cell{N.Code{}, Nil{}}, False{}) ++ "</template>
<template id=\"new-text\">" ++ Page.cell(N.Cell{N.Text{}, Nil{}}, True{}) ++ "</template>
<script>" ++ Page.script() ++ "</script>
</body>
</html>
"
