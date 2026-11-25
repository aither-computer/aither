# From the cells of a notebook to a Bend program, and from the report of
# bend back to the cells.
#
# To run a cell, the notebook makes one program from the code cells above
# it and the cell itself. Bend wants each import at the top of a file and
# one main, so:
#
# - each import line moves to the top of the program, and a blank line
#   takes its place, so that the line numbers of the cell do not change;
# - the main of a cell above the target gets the name Cell<n>.main.
#
# bend reports an error with the line numbers of the program. Out.line
# changes them to the line numbers of the cell.

import Base
import ./notebook.bend as N

# A code cell that goes in the program. last: it is the cell to run.
type Used is Data:
  Used{cell: Nat, last: Bool, src: List<&2, String>}

# The count of lines that a cell has in the program.
type Part is Data:
  Part{cell: Nat, size: Nat}

# A line of a cell. Both numbers start at 1.
type Spot is Data:
  Spot{cell: Nat, line: Nat}

type Prog is Data:
  Prog{head: List<&2, String>, body: List<&2, String>, parts: List<&2, Part>}

# The report of a run, as the page shows it.
type Report is Data:
  Report{ok: Bool, spot: Maybe<&2, Spot>, out: String, err: String}

# The cells to use
# ----------------

def Prog.used.put(mode: N.Mode, u: Used, rest: List<&2, Used>) ->
  List<&2, Used>:
  match mode:
    case N.Code{}:
      u <> rest
    case N.Text{}:
      rest

# The code cells from the first cell to cell k. i is the number of the
# first cell in the list; cell numbers start at 1.
def Prog.used(cells: List<&2, N.Cell>, k: Nat, +i: Nat) -> List<&2, Used>:
  match cells k:
    case Nil{} _:
      Nil{}
    case N.Cell{mode, src} <> t 0n:
      Prog.used.put(mode, Used{i, True{}, src}, Nil{})
    case N.Cell{mode, src} <> t 1n+p:
      Prog.used.put(mode, Used{i, False{}, src}, Prog.used(t, p, 1n+i))

# The lines of a cell
# -------------------

def Prog.is_import(line: String) -> Bool:
  String.starts_with(line, "import ")

def Prog.rename.put(+tag: String, pre: String, post: String,
  hit: Maybe<&2, String>, other: String) -> String:
  match hit:
    case None{}:
      other
    case Some{rest}:
      pre ++ tag ++ post ++ rest

# A line that starts the def of main, with main under the name <tag>.main.
# All other lines stay as they are.
def Prog.rename(+tag: String, +line: String) -> String:
  Prog.rename.put(tag, "def ", ".main(", N.Text.cut("def main(", line),
    Prog.rename.put(tag, "def ", ".main?(", N.Text.cut("def main?(", line),
      Prog.rename.put(tag, "@unsafe def ", ".main(",
        N.Text.cut("@unsafe def main(", line), line)))

# A line of a cell as it goes in the program.
def Prog.line(+tag: String, last: Bool, +line: String) -> String:
  Bool.pick(Unit -> String, Prog.is_import(line),
    u => "",
    u => Bool.pick(Unit -> String, last, v => line,
      v => Prog.rename(tag, line))(Unit{}))(Unit{})

def Prog.lines(+tag: String, +last: Bool, src: List<&2, String>) ->
  List<&2, String>:
  match src:
    case Nil{}:
      Nil{}
    case h <> t:
      Prog.line(tag, last, h) <> Prog.lines(tag, last, t)

def Prog.tag(cell: Nat) -> String:
  "Cell" ++ Nat.show(cell)

def Prog.body(used: List<&2, Used>) -> List<&2, String>:
  match used:
    case Nil{}:
      Nil{}
    case Used{cell, last, src} <> t:
      List.append(&2, String, Prog.lines(Prog.tag(cell), last, src),
        Prog.body(t))

def Prog.parts(used: List<&2, Used>) -> List<&2, Part>:
  match used:
    case Nil{}:
      Nil{}
    case Used{cell, last, src} <> t:
      Part{cell, List.length(&2, String, src)} <> Prog.parts(t)

# The imports
# -----------

# h in front of rest, unless drop.
def Prog.keep(h: String, rest: List<&2, String>, drop: Bool) ->
  List<&2, String>:
  match drop:
    case False{}:
      h <> rest
    case True{}:
      rest

def Prog.imports.of(src: List<&2, String>, rest: List<&2, String>) ->
  List<&2, String>:
  match src:
    case Nil{}:
      rest
    case +h <> t:
      Prog.keep(String.trim_end(h), Prog.imports.of(t, rest),
        Bool.not(Prog.is_import(h)))

def Prog.imports(used: List<&2, Used>) -> List<&2, String>:
  match used:
    case Nil{}:
      Nil{}
    case Used{cell, last, src} <> t:
      Prog.imports.of(src, Prog.imports(t))

# Each import one time. The program always imports Base first.
def Prog.uniq(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case +h <> +t:
      Prog.keep(h, Prog.uniq(t), Bool.or(String.eq(h, "import Base"),
        List.contains(~String, ~String.eq, t, h)))

def Prog.head(used: List<&2, Used>) -> List<&2, String>:
  "import Base" <> Prog.uniq(Prog.imports(used))

# The program
# -----------

# The program that runs cell k. k starts at 0.
def Prog.build(cells: List<&2, N.Cell>, k: Nat) -> Prog:
  +used = Prog.used(cells, k, 1n)
  head body = Prog.head(used) Prog.body(used)
  Prog{head, body, Prog.parts(used)}

def Prog.text(prog: Prog) -> String:
  match prog:
    case Prog{head, body, parts}:
      String.join(List.append(&2, String, head, body), "\n") ++ "\n"

# The line map
# ------------

def Prog.find.put(here: Bool, cell: Nat, n: Nat, rest: Maybe<&2, Spot>) ->
  Maybe<&2, Spot>:
  match here:
    case False{}:
      rest
    case True{}:
      Some{Spot{cell, 1n+n}}

# The cell that holds line n of the body. n starts at 0.
def Prog.find(parts: List<&2, Part>, +n: Nat) -> Maybe<&2, Spot>:
  match parts:
    case Nil{}:
      None{}
    case Part{cell, +size} <> t:
      Prog.find.put(Nat.is_lt(n, size), cell, n,
        Prog.find(t, Nat.sub(n, size)))

# The cell that holds line n of the program. n starts at 1. None for a
# line of the head.
def Prog.spot(+head: Nat, parts: List<&2, Part>, +n: Nat) -> Maybe<&2, Spot>:
  Bool.pick(Unit -> Maybe<&2, Spot>, Nat.is_gt(n, head),
    u => Prog.find(parts, Nat.sub(n, 1n+head)),
    u => None{})(Unit{})

# The report of bend
# ------------------

# The start of a report line that shows code: spaces, a line number, then
# " |", or ">|" on the line of the error.
type Gutter is Data:
  Gutter{width: Nat, num: Nat, hit: Bool, rest: String}

def Out.spaces.inc(r: Nat & String) -> Nat & String:
  (n, s) = r
  (1n+n, s)

def Out.spaces(s: String) -> Nat & String:
  match s:
    case SNil{}:
      (0n, SNil{})
    case SCon{+h, +t}:
      Bool.pick(Unit -> Nat & String, Char.is_eq(h, ' '),
        u => Out.spaces.inc(Out.spaces(t)),
        u => (0n, SCon{h, t}))(Unit{})

def Out.digits.put(h: Char, r: String & String) -> String & String:
  (ds, s) = r
  (SCon{h, ds}, s)

def Out.digits(s: String) -> String & String:
  match s:
    case SNil{}:
      (SNil{}, SNil{})
    case SCon{+h, +t}:
      Bool.pick(Unit -> String & String, Char.is_digit(h),
        u => Out.digits.put(h, Out.digits(t)),
        u => (SNil{}, SCon{h, t}))(Unit{})

def Out.gutter.end(pad: Nat, +ds: String, s: String) -> Maybe<&2, Gutter>:
  match s:
    case SCon{+c, SCon{bar, rest}}:
      Bool.pick(Maybe<&2, Gutter>,
        Bool.and(Bool.not(String.is_empty(ds)),
          Bool.and(Char.is_eq(bar, '|'),
            Bool.or(Char.is_eq(c, ' '), Char.is_eq(c, '>')))),
        Some{Gutter{Nat.add(pad, String.length(ds)),
          Maybe.default(&2, Nat, Nat.read(ds), 0n), Char.is_eq(c, '>'), rest}},
        None{})
    case _:
      None{}

def Out.gutter.num(pad: Nat, r: String & String) -> Maybe<&2, Gutter>:
  (ds, s) = r
  Out.gutter.end(pad, ds, s)

def Out.gutter.pad(r: Nat & String) -> Maybe<&2, Gutter>:
  (pad, s) = r
  Out.gutter.num(pad, Out.digits(s))

def Out.gutter(line: String) -> Maybe<&2, Gutter>:
  Out.gutter.pad(Out.spaces(line))

def Out.pad(width: Nat, +s: String) -> String:
  String.repeat(" ", Nat.sub(width, String.length(s))) ++ s

def Out.line.at(width: Nat, hit: Bool, rest: String, line: String,
  spot: Maybe<&2, Spot>) -> String:
  match spot:
    case None{}:
      line
    case Some{Spot{cell, n}}:
      Out.pad(width, Nat.show(n)) ++ Bool.pick(String, hit, ">|", " |") ++ rest

def Out.line.put(+head: Nat, +parts: List<&2, Part>, line: String,
  g: Maybe<&2, Gutter>) -> String:
  match g:
    case None{}:
      line
    case Some{Gutter{width, num, hit, rest}}:
      Out.line.at(width, hit, rest, line, Prog.spot(head, parts, num))

# A report line with the line number of the cell, not of the program.
def Out.line(+head: Nat, +parts: List<&2, Part>, +line: String) -> String:
  Out.line.put(head, parts, line, Out.gutter(line))

# The notes of bend that do not help in a notebook.
def Out.noise(+line: String) -> Bool:
  Bool.or(String.eq(line, "Use --verdict for mathematical validity."),
    Bool.and(String.starts_with(line, "bend "),
      String.contains(line, "is available")))

def Out.lines(+head: Nat, +parts: List<&2, Part>, xs: List<&2, String>) ->
  List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case +h <> t:
      Prog.keep(Out.line(head, parts, h), Out.lines(head, parts, t),
        Out.noise(h))

def Out.where.put(+head: Nat, +parts: List<&2, Part>, g: Maybe<&2, Gutter>,
  rest: Maybe<&2, Spot>) -> Maybe<&2, Spot>:
  match g:
    case Some{Gutter{width, num, True{}, tail}}:
      Maybe.or(&2, Spot, Prog.spot(head, parts, num), rest)
    case _:
      rest

# The first line that bend marks as the place of the error.
def Out.where(+head: Nat, +parts: List<&2, Part>, xs: List<&2, String>) ->
  Maybe<&2, Spot>:
  match xs:
    case Nil{}:
      None{}
    case h <> t:
      Out.where.put(head, parts, Out.gutter(h), Out.where(head, parts, t))

def Out.text(+head: Nat, +parts: List<&2, Part>, text: String) -> String:
  String.join(
    N.Text.trail(Out.lines(head, parts, String.lines(text))), "\n")

# The report of a run of prog: the exit status and the two outputs of bend.
def Out.report(prog: Prog, status: U32, out: String, +err: String) -> Report:
  match prog:
    case Prog{head, body, +parts}:
      +n = List.length(&2, String, head)
      a b = Out.text(n, parts, out) Out.text(n, parts, err)
      Report{U32.is_eq(status, 0), Out.where(n, parts, String.lines(err)), a, b}
