# The console: the dashboard of an aither cluster, on the main machine.
#
# The page shows the cluster, its machines, the parts of aither on them,
# and links to the parts that have a page (the notebook first). It has the
# look of the notebook (notebook/DESIGN.md).
#
# The facts come from a CSV file that the installer writes (computers
# writes /etc/aither/console.csv at each deploy). Each row starts with its
# kind:
#
#   cluster,<name>,<backend>,<image>,<deployed at>
#   machine,<name>,<vm>,<roles>,<tailnet address>
#   link,<title>,<path>,<note>
#   package,<name>,<version>
#
# A row of an other kind, or with an other count of fields, is skipped.
# The functions are pure. main.bend serves the page.

import Base
import ../frame/csv.bend as C
import ../notebook/page.bend as G

type Cluster is Data:
  Cluster{name: String, backend: String, image: String, deployed: String}

type Machine is Data:
  Machine{name: String, vm: String, roles: String, tailnet: String}

# path: a path on this server, for example /notebook/. The token of the
# console goes with it.
type Link is Data:
  Link{title: String, path: String, note: String}

type Package is Data:
  Package{name: String, version: String}

type Facts is Data:
  Facts{cluster: Cluster, machines: List<&2, Machine>, links: List<&2, Link>,
    packages: List<&2, Package>}

# The facts
# ---------

def Facts.none() -> Facts:
  Facts{Cluster{"aither", "", "", ""}, Nil{}, Nil{}, Nil{}}

def Cluster.name(c: Cluster) -> String:
  match c:
    case Cluster{n, b, i, d}:
      n

type Tag is Data:
  KCluster{}
  KMachine{}
  KLink{}
  KPackage{}
  KOther{}

def Tag.of(+s: String) -> Tag:
  Bool.pick(Tag, String.eq(s, "cluster"), KCluster{},
    Bool.pick(Tag, String.eq(s, "machine"), KMachine{},
      Bool.pick(Tag, String.eq(s, "link"), KLink{},
        Bool.pick(Tag, String.eq(s, "package"), KPackage{}, KOther{}))))

def Facts.cluster(fs: List<&2, String>, f: Facts) -> Facts:
  match fs:
    case n <> b <> i <> d <> Nil{}:
      match f:
        case Facts{c, ms, ls, ps}:
          Facts{Cluster{n, b, i, d}, ms, ls, ps}
    case _:
      f

def Facts.machine(fs: List<&2, String>, f: Facts) -> Facts:
  match fs:
    case n <> v <> r <> t <> Nil{}:
      match f:
        case Facts{c, ms, ls, ps}:
          Facts{c, Machine{n, v, r, t} <> ms, ls, ps}
    case _:
      f

def Facts.link(fs: List<&2, String>, f: Facts) -> Facts:
  match fs:
    case t <> p <> n <> Nil{}:
      match f:
        case Facts{c, ms, ls, ps}:
          Facts{c, ms, Link{t, p, n} <> ls, ps}
    case _:
      f

def Facts.package(fs: List<&2, String>, f: Facts) -> Facts:
  match fs:
    case n <> v <> Nil{}:
      match f:
        case Facts{c, ms, ls, ps}:
          Facts{c, ms, ls, Package{n, v} <> ps}
    case _:
      f

def Facts.put.go(k: Tag, fs: List<&2, String>, f: Facts) -> Facts:
  match k:
    case KCluster{}:
      Facts.cluster(fs, f)
    case KMachine{}:
      Facts.machine(fs, f)
    case KLink{}:
      Facts.link(fs, f)
    case KPackage{}:
      Facts.package(fs, f)
    case KOther{}:
      f

# One row in front of the facts of the rows after it.
def Facts.put(row: List<&2, String>, f: Facts) -> Facts:
  match row:
    case Nil{}:
      f
    case +h <> t:
      Facts.put.go(Tag.of(h), t, f)

def Facts.of(rows: C.Rows()) -> Facts:
  match rows:
    case Nil{}:
      Facts.none()
    case h <> t:
      Facts.put(h, Facts.of(t))

# The facts of the text of a CSV file.
def Facts.read(text: String) -> Facts:
  Facts.of(C.Csv.decode(text))

# The rows of the facts, in the order that Facts.of reads them back.
def Facts.machine.rows(ms: List<&2, Machine>, rest: C.Rows()) -> C.Rows():
  match ms:
    case Nil{}:
      rest
    case Machine{n, v, r, t} <> tl:
      ["machine", n, v, r, t] <> Facts.machine.rows(tl, rest)

def Facts.link.rows(ls: List<&2, Link>, rest: C.Rows()) -> C.Rows():
  match ls:
    case Nil{}:
      rest
    case Link{t, p, n} <> tl:
      ["link", t, p, n] <> Facts.link.rows(tl, rest)

def Facts.package.rows(ps: List<&2, Package>, rest: C.Rows()) -> C.Rows():
  match ps:
    case Nil{}:
      rest
    case Package{n, v} <> tl:
      ["package", n, v] <> Facts.package.rows(tl, rest)

def Facts.rows(f: Facts) -> C.Rows():
  match f:
    case Facts{Cluster{n, b, i, d}, ms, ls, ps}:
      ["cluster", n, b, i, d] <> Facts.machine.rows(ms,
        Facts.link.rows(ls, Facts.package.rows(ps, Nil{})))

# The page
# --------

def Esc(s: String) -> String:
  G.Html.esc(s)

# A text, or an italic dash when it is empty: a state that is not
# important is italic (notebook/DESIGN.md).
def Page.or_none(+s: String) -> String:
  Bool.pick(String, String.is_empty(s), "<i>none</i>", Esc(s))

def Page.window(title: String, body: String) -> String:
  "<section class=\"window\"><div class=\"title\"><span class=\"close\" aria-hidden=\"true\"></span><h2>" ++
    Esc(title) ++ "</h2></div><div class=\"pane\">" ++ body ++ "</div></section>"

def Page.field(name: String, +value: String) -> String:
  "<tr><th>" ++ Esc(name) ++ "</th><td>" ++ Page.or_none(value) ++ "</td></tr>"

def Page.cluster(c: Cluster) -> String:
  match c:
    case Cluster{n, b, +i, d}:
      Page.window("Cluster", "<table class=\"facts\">" ++
        Page.field("Name", n) ++ Page.field("Backend", b) ++
        Page.field("Image", i) ++ Page.field("Deployed", d) ++ "</table>")

# open: the request has the token. Without it, the page hides the tailnet
# addresses and the links.
def Page.tailnet(open: Bool, +t: String) -> String:
  match open:
    case True{}:
      "<code>" ++ Page.or_none(t) ++ "</code>"
    case False{}:
      "<i>with the token</i>"

def Page.machine.rows(ms: List<&2, Machine>, +open: Bool) -> String:
  match ms:
    case Nil{}:
      ""
    case Machine{n, v, r, +t} <> tl:
      "<tr><td>" ++ Esc(n) ++ "</td><td><code>" ++ Esc(v) ++ "</code></td><td>" ++
        Esc(r) ++ "</td><td>" ++ Page.tailnet(open, t) ++ "</td></tr>" ++
        Page.machine.rows(tl, open)

def Page.machines(+ms: List<&2, Machine>, open: Bool) -> String:
  Page.window("Machines", Bool.pick(String,
    Nat.is_eq(List.length(&2, Machine, ms), 0n),
    "<p><i>The installer wrote no machines.</i></p>",
    "<table class=\"list\"><tr><th>Machine</th><th>VM</th><th>Roles</th><th>Tailnet</th></tr>" ++
      Page.machine.rows(ms, open) ++ "</table>"))

# The query of a link: the token, or nothing when the console is open.
def Page.query(+token: String) -> String:
  Bool.pick(String, String.is_empty(token), "", "?token=" ++ Esc(token))

def Page.link.rows(ls: List<&2, Link>, +token: String) -> String:
  match ls:
    case Nil{}:
      ""
    case Link{t, p, n} <> tl:
      "<li><a class=\"button\" href=\"" ++ Esc(p) ++ Page.query(token) ++
        "\">" ++ Esc(t) ++ "</a> " ++ Esc(n) ++ "</li>" ++ Page.link.rows(tl, token)

def Page.links(ls: List<&2, Link>, token: String, open: Bool) -> String:
  match open:
    case True{}:
      Page.window("Open", "<ul class=\"links\">" ++ Page.link.rows(ls, token) ++ "</ul>")
    case False{}:
      Page.window("Open", "<p>The notebook runs code, so it needs the token of the cluster.</p><form class=\"token\" action=\"/\" method=\"get\"><input name=\"token\" placeholder=\"token\" autocomplete=\"off\" aria-label=\"token\"><button>Open</button></form>")

def Page.package.rows(ps: List<&2, Package>) -> String:
  match ps:
    case Nil{}:
      ""
    case Package{n, v} <> tl:
      "<tr><td><code>" ++ Esc(n) ++ "</code></td><td>" ++ Esc(v) ++ "</td></tr>" ++
        Page.package.rows(tl)

def Page.packages(ps: List<&2, Package>) -> String:
  Page.window("Packages", "<table class=\"list\"><tr><th>Package</th><th>Version</th></tr>" ++
    Page.package.rows(ps) ++ "</table>")

# The steps of the first example, Iris from start to end. A step that
# works is black on white; a step that comes next is italic.
def Page.flow() -> String:
  Page.window("Iris, end to end",
    "<ol class=\"flow\"><li><b>Data</b><span>frame: read CSV</span></li><li><b>Train</b><span>learn: softmax classifier</span></li><li><b>Record</b><span>track: runs in files</span></li><li class=\"next\"><b>Serve</b><span>serve: next</span></li></ol>")

def Page.style() -> String:
  "
.desk { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 18px; max-width: 980px; margin: 0 auto; padding: 24px 16px; }
.desk .window { max-width: none; margin: 0; }
.wide { grid-column: 1 / -1; }
.title h2 { position: relative; margin: 0; padding: 0 8px; background: #fff; font: bold 12px/19px var(--chrome); }
.pane { padding: 10px 12px 12px; }
table { width: 100%; border-collapse: collapse; }
th, td { text-align: left; padding: 2px 6px 2px 0; vertical-align: top; }
.facts th { width: 96px; font: bold 12px/16px var(--chrome); }
.facts td { overflow-wrap: anywhere; }
.list th { font: bold 12px/16px var(--chrome); border-bottom: 1px solid #000; }
code { font: 12px/16px var(--mono); }
.links { list-style: none; margin: 0; padding: 0; }
.links li { margin: 0 0 8px; }
a.button { display: inline-block; font: bold 12px/16px var(--chrome); color: #000; text-decoration: none; background: #fff; border: 1px solid #000; border-radius: 6px; padding: 1px 10px; margin-right: 6px; }
a.button:active, a.button:hover { background: #000; color: #fff; }
.flow { display: flex; flex-wrap: wrap; gap: 10px; margin: 0; padding: 0; list-style: none; counter-reset: step; }
.flow li { flex: 1 1 150px; border: 1px solid #000; box-shadow: 1px 1px 0 #000; padding: 6px 8px; counter-increment: step; }
.flow li b { display: block; font: bold 14px/18px var(--chrome); }
.flow li b::before { content: counter(step) '. '; }
.flow li span { font: 12px/16px var(--body); }
.flow li.next { font-style: italic; background: var(--dots); }
.flow li.next b, .flow li.next span { background: #fff; padding: 0 2px; }
.token { display: flex; gap: 8px; }
.token input { flex: 1; min-width: 0; padding: 2px 6px; border: 1px solid #000; border-radius: 0; font: 12px/16px var(--mono); outline: none; }
.token input:focus { box-shadow: inset 0 0 0 1px #000; }
"

# The dashboard. token: the token of the console; each link carries it.
# open: the request has the token.
def Page.html(+token: String, +open: Bool, f: Facts) -> String:
  match f:
    case Facts{+c, +ms, ls, ps}:
      "<!doctype html>
<html lang=\"en\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>" ++ Esc(Cluster.name(c)) ++ " - aither</title>
<style>" ++ G.Page.style() ++ Page.style() ++ "</style>
</head>
<body>
<header class=\"menubar\">
<span class=\"logo\">" ++ G.Page.icon() ++ "aither</span>
<span id=\"state\">" ++ Esc(Cluster.name(c)) ++ " - " ++
        Nat.show(List.length(&2, Machine, ms)) ++ " machines</span>
</header>
<main class=\"desk\">
<div class=\"wide\">" ++ Page.flow() ++ "</div>
" ++ Page.links(ls, token, open) ++ Page.cluster(c) ++ "
<div class=\"wide\">" ++ Page.machines(ms, open) ++ "</div>
" ++ Page.packages(ps) ++ "
</main>
</body>
</html>
"
