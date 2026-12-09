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

# The look of the Macintosh System 1 (1984): one bit, black and white, a
# gray desk of dots, a menu bar, and a window with a striped title bar.
# notebook/DESIGN.md lists the parts. The style is in parts for the same
# reason as the script below.
def Page.style.p1() -> String:
  "
:root {
  --chrome: Chicago, ChicagoFLF, Geneva, 'Helvetica Neue', Arial, sans-serif;
  --body: Geneva, 'Helvetica Neue', Arial, sans-serif;
  --mono: Monaco, 'Courier New', monospace;
  --dots: repeating-conic-gradient(#000 0 25%, #fff 0 50%) 0 0 / 2px 2px;
  --lines: repeating-linear-gradient(#000 0 1px, #fff 1px 2px);
}
* { box-sizing: border-box; }
html { color-scheme: light; -webkit-font-smoothing: none; font-smooth: never; }
body { margin: 0; min-height: 100vh; background: var(--dots); color: #000; font: 12px/16px var(--body); cursor: default; }
::selection { background: #000; color: #fff; }
button { font: bold 12px/16px var(--chrome); color: #000; background: #fff; border: 1px solid #000; border-radius: 6px; padding: 1px 10px; cursor: default; }
button:active { background: #000; color: #fff; }
.menubar { position: sticky; top: 0; z-index: 3; display: flex; align-items: center; height: 20px; padding: 0 8px; background: #fff; border-bottom: 1px solid #000; }
.menubar button { height: 19px; border: 0; border-radius: 0; padding: 0 10px; }
.menubar button:hover { background: #000; color: #fff; }
.menubar select { height: 17px; margin: 0 6px; border: 1px solid #000; border-radius: 0; background: #fff; font: inherit; }
.logo { display: flex; align-items: center; gap: 6px; padding: 0 10px 0 4px; font: bold 12px var(--chrome); }
.logo svg { display: block; width: 16px; height: 16px; shape-rendering: crispEdges; }
#state { margin-left: auto; padding: 0 4px; font: 12px var(--body); }
.desk { padding: 24px 16px 45vh; }
.window { max-width: 940px; margin: 0 auto; background: #fff; border: 1px solid #000; box-shadow: 1px 1px 0 #000; }
.title { position: sticky; top: 20px; z-index: 2; display: flex; justify-content: center; height: 19px; background: #fff; border-bottom: 1px solid #000; }
.title::before { content: ''; position: absolute; left: 1px; right: 1px; top: 4px; height: 11px; background: var(--lines); }
.close { position: absolute; left: 8px; top: 3px; width: 13px; height: 13px; background: #fff; border: 1px solid #000; outline: 1px solid #fff; }
#name { position: relative; padding: 0 8px; background: #fff; font: bold 12px/19px var(--chrome); }
#cells { padding: 18px 14px 8px 8px; counter-reset: cell; }
"

def Page.style.p2() -> String:
  ".cell { counter-increment: cell; display: grid; grid-template-columns: 46px minmax(0, 1fr); gap: 0 8px; margin: 0 0 14px; position: relative; }
.side { text-align: right; padding-top: 6px; font: 10px/14px var(--body); }
.side::after { content: '[' counter(cell) ']'; display: block; margin-top: 4px; }
.run { padding: 0 6px; font-size: 10px; line-height: 16px; }
.text .run { visibility: hidden; }
.busy .run { animation: blink 0.6s steps(1) infinite; }
.busy, .busy .src { cursor: wait; }
@keyframes blink { 0% { background: #000; color: #fff; } 50% { background: #fff; color: #000; } }
.ops { position: absolute; right: 4px; top: -9px; display: none; gap: 2px; padding: 0 3px; background: #fff; }
.cell:hover .ops, .cell:focus-within .ops { display: flex; }
.ops button { border-radius: 0; padding: 0 6px; font-size: 10px; line-height: 14px; }
.ops button:hover { background: #000; color: #fff; }
.src { display: block; width: 100%; resize: none; overflow: hidden; min-height: 34px; padding: 6px 8px; border: 1px solid #000; border-radius: 0; background: #fff; color: #000; font: 12px/16px var(--mono); tab-size: 2; white-space: pre; overflow-x: auto; outline: none; caret-color: #000; }
.src:focus { box-shadow: inset 0 0 0 1px #000; }
.text .src { display: none; white-space: pre-wrap; }
.text.edit .src { display: block; }
.text.edit .view { display: none; }
.view { padding: 2px 8px; min-height: 24px; overflow-wrap: break-word; font: 13px/18px var(--body); }
.code .view { display: none; }
.view:empty::before { content: 'Empty text cell. Double-click to edit.'; font-style: italic; }
.view h1, .view h2, .view h3, .view h4 { margin: 10px 0 6px; font-family: var(--chrome); font-weight: bold; line-height: 1.2; }
.view h1 { font-size: 24px; padding-bottom: 4px; border-bottom: 2px solid #000; }
.view h2 { font-size: 18px; } .view h3 { font-size: 14px; }
.view p, .view ul, .view pre { margin: 6px 0; }
.view code, .view pre { font: 12px/16px var(--mono); }
.view code { padding: 0 3px; border: 1px dotted #000; }
.view pre { padding: 6px 8px; border: 1px solid #000; overflow-x: auto; }
.view pre code { border: 0; padding: 0; }
"

def Page.style.p3() -> String:
  ".out:empty { display: none; }
.res { margin-top: 6px; border: 1px solid #000; }
.res.fail { border: 3px double #000; }
.bar { display: flex; align-items: center; gap: 10px; padding: 1px 6px; border-bottom: 1px solid #000; font: 10px/16px var(--body); }
.state { font: bold 10px/16px var(--chrome); }
.fail .bar { background: #000; color: #fff; }
.where { font-size: 10px; line-height: 14px; padding: 0 6px; }
.time { margin-left: auto; }
.res pre { margin: 0; padding: 6px 8px; font: 12px/16px var(--mono); white-space: pre-wrap; overflow-wrap: anywhere; }
.res .stdout + .stderr { border-top: 1px dotted #000; }
.res .stderr { white-space: pre; overflow-x: auto; }
.res .none { font-style: italic; }
::-webkit-scrollbar { width: 16px; height: 16px; background: var(--dots); }
::-webkit-scrollbar-thumb { background: #fff; border: 1px solid #000; }
::-webkit-scrollbar-corner { background: #fff; }
@media (max-width: 600px) {
  .cell { grid-template-columns: 34px minmax(0, 1fr); }
  .desk { padding: 12px 6px 45vh; }
}
"

def Page.style() -> String:
  Page.style.p1() ++ Page.style.p2() ++ Page.style.p3()

# The icon of aither in the menu bar: a notebook of 16 by 16 dots.
def Page.icon() -> String:
  "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M3 1h11v14H3z\"/><path fill=\"#fff\" d=\"M5 2h8v12H5z\"/><path d=\"M1 3h4v1H1zM1 6h4v1H1zM1 9h4v1H1zM1 12h4v1H1zM7 5h5v1H7zM7 8h5v1H7zM7 11h3v1H7z\"/></svg>"

# A string literal that is too large stops the build, so the script is in
# parts.
def Page.script.p1() -> String:
  "
const NL = String.fromCharCode(10);
const BS = String.fromCharCode(92);
let TOKEN = document.body.dataset.token;
const FILE = document.body.dataset.file;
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

// The address of a notebook, with the token when the server wants one.
function where(file) {
  return '?file=' + encodeURIComponent(file) + (TOKEN ? '&token=' + TOKEN : '');
}

// The server makes a new token at each start. A page from before that
// start has the old token. It asks for the new address and keeps its cells.
function renew() {
  const a = prompt('The server started again, so this page has an old token.' + NL +
    'Paste the new address that the server printed:');
  if (!a) return false;
  TOKEN = a.includes('token=') ? a.split('token=')[1].split('&')[0].trim() : a.trim();
  history.replaceState(null, '', where(FILE));
  return true;
}

async function post(path, body, again) {
  const sep = path.includes('?') ? '&' : '?';
  const used = TOKEN;
  let r;
  try { r = await fetch(path + sep + 'file=' + encodeURIComponent(FILE) + '&token=' + used, { method: 'POST', body }); }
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
  box.innerHTML = await post('cells', text());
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
  try { out.innerHTML = await post('run?cell=' + k, text()); }
  catch (e) { out.textContent = String(e); }
  c.classList.remove('busy');
}

async function show(c) {
  try {
    c.querySelector('.view').innerHTML = await post('markdown', src(c).value);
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
    await post('save', text());
    say('saved ' + new Date().toLocaleTimeString());
  } catch (e) { say('not saved: ' + e.message); }
}

// Runs the code cells one after the other, from the top. A cell can then
// read a file that a cell above it wrote.
async function runAll() {
  await settle();
  const cells = all().filter((c) => c.dataset.mode === 'code');
  for (let i = 0; i < cells.length; i++) {
    say('running ' + (i + 1) + ' of ' + cells.length);
    await run(cells[i]);
  }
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
  "// Opens an other notebook. Changes that are not saved stay only on a yes.
function open(file) {
  if (state.textContent === 'edited' &&
    !confirm('This notebook has changes that are not saved. Leave it?')) return false;
  location.href = where(file);
  return true;
}

// Makes a new notebook file on the server and opens it.
async function make() {
  let n = prompt('The name of the new notebook (letters, digits, -, _):');
  if (!n) return;
  n = n.trim();
  if (!n.endsWith('.bend')) n += '.bend';
  try { await post('new?name=' + encodeURIComponent(n), ''); open(n); }
  catch (e) { say('not made: ' + e.message); }
}

const files = document.getElementById('files');
files.addEventListener('change', () => { if (!open(files.value)) files.value = FILE; });

const acts = {
  'new': () => make(),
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

def Page.option(+name: String, +file: String) -> String:
  "<option" ++ Bool.pick(String, String.eq(name, file), " selected", "") ++ ">" ++
    Html.esc(name) ++ "</option>"

def Page.options(names: List<&2, String>, +file: String) -> String:
  match names:
    case Nil{}:
      ""
    case +h <> t:
      Page.option(h, file) ++ Page.options(t, file)

def Page.has(names: List<&2, String>, +file: String) -> Bool:
  match names:
    case Nil{}:
      False{}
    case h <> t:
      Bool.or(String.eq(h, file), Page.has(t, file))

# The list of the notebooks, with the open one first when it is not saved.
def Page.files(+names: List<&2, String>, +file: String) -> String:
  "<select id=\"files\" title=\"Open a notebook\">" ++
    Bool.pick(String, Page.has(names, file), "",
      Page.option(file, file)) ++
    Page.options(names, file) ++ "</select>"

# The page of a notebook. token: the page sends it with each request; it
# is empty when a proxy checks the users. file: the name of the notebook.
# files: the names of all the notebooks of the server.
def Page.html(token: String, +name: String, +files: List<&2, String>,
  cells: List<&2, N.Cell>) -> String:
  "<!doctype html>
<html lang=\"en\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>" ++ Html.esc(name) ++ " - Aither Notebook</title>
<style>" ++ Page.style() ++ "</style>
</head>
<body data-token=\"" ++ Html.esc(token) ++ "\" data-file=\"" ++ Html.esc(name) ++ "\">
<header class=\"menubar\">
<span class=\"logo\">" ++ Page.icon() ++ "aither</span>
" ++ Page.files(files, name) ++ "
<button data-do=\"new\" title=\"Make a new notebook\">New</button>
<button data-do=\"run-all\" title=\"Run all code cells\">Run all</button>
<button data-do=\"save\" title=\"Save (Ctrl+S)\">Save</button>
<span id=\"state\"></span>
</header>
<div class=\"desk\">
<div class=\"window\">
<div class=\"title\"><span class=\"close\" aria-hidden=\"true\"></span><span id=\"name\">" ++ Html.esc(name) ++ "</span></div>
<main id=\"cells\">
" ++ Page.cells(cells) ++ "</main>
</div>
</div>
<template id=\"new-code\">" ++ Page.cell(N.Cell{N.Code{}, Nil{}}, False{}) ++ "</template>
<template id=\"new-text\">" ++ Page.cell(N.Cell{N.Text{}, Nil{}}, True{}) ++ "</template>
<script>" ++ Page.script() ++ "</script>
</body>
</html>
"
