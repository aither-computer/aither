# The notebook model and its file format.
#
# A notebook is a list of cells. A cell holds code or text (markdown).
# On disk a notebook is a Bend file in the "percent" format:
#
#   # %% [markdown]
#   # # A title
#   # %%
#   def main() -> U32:
#     42
#
# A line that starts with "# %%" starts a cell. The lines of a text cell
# are Bend comments, so the checker ignores them.

import Base

type Mode is Data:
  Code{}
  Text{}

type Cell is Data:
  Cell{mode: Mode, src: List<&2, String>}

# A line of the file: the mark that starts a cell, or a line of its body.
type Line is Data:
  Mark{mode: Mode}
  Body{text: String}

# Strings
# -------

# Some{rest} when s is p followed by rest.
def Text.cut(p: String, s: String) -> Maybe<&2, String>:
  match p s:
    case SNil{} rest:
      Some{rest}
    case SCon{x, xt} SNil{}:
      None{}
    case SCon{x, xt} SCon{y, yt}:
      Bool.pick(Unit -> Maybe<&2, String>, Char.is_eq(x, y),
        u => Text.cut(xt, yt), u => None{})(Unit{})

def Text.blank(s: String) -> Bool:
  String.is_empty(String.trim_start(s))

# Drops the blank lines at the start of a list.
def Text.lead(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case +h <> +t:
      Bool.pick(Unit -> List<&2, String>, Text.blank(h),
        u => Text.lead(t), u => h <> t)(Unit{})

# Drops the blank lines at the end of a list.
def Text.trail(xs: List<&2, String>) -> List<&2, String>:
  List.reverse(&2, String, Text.lead(List.reverse(&2, String, xs)))

# Text cells
# ----------

def Text.quote.put(mark: Bool, h: Char, t: String) -> String:
  match mark:
    case False{}:
      SCon{'#', SCon{' ', SCon{h, t}}}
    case True{}:
      SCon{'#', SCon{'\\', SCon{h, t}}}

# A line of a text cell as a Bend comment: "# " and the line. A line that
# starts with "%" gets "#\" in front, so that it is never a cell mark.
def Text.quote(s: String) -> String:
  match s:
    case SNil{}:
      "#"
    case SCon{+h, t}:
      Text.quote.put(Char.is_eq(h, '%'), h, t)

def Text.unquote.gap(s: String) -> String:
  match s:
    case SNil{}:
      SNil{}
    case SCon{+h, +t}:
      Bool.pick(String, Bool.or(Char.is_eq(h, ' '), Char.is_eq(h, '\\')),
        t, SCon{h, t})

# The opposite of Text.quote. A line that is not a comment stays as it is.
def Text.unquote(s: String) -> String:
  match s:
    case SNil{}:
      SNil{}
    case SCon{+h, +t}:
      Bool.pick(String, Char.is_eq(h, '#'), Text.unquote.gap(t), SCon{h, t})

# Lines
# -----

def Line.wrap(mode: Mode, s: String) -> String:
  match mode:
    case Code{}:
      s
    case Text{}:
      Text.quote(s)

def Line.unwrap(mode: Mode, s: String) -> String:
  match mode:
    case Code{}:
      s
    case Text{}:
      Text.unquote(s)

def Line.unwrap_all(+mode: Mode, xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Line.unwrap(mode, h) <> Line.unwrap_all(mode, t)

# Cells to lines
# --------------

def Cell.body(+mode: Mode, src: List<&2, String>, rest: List<&2, Line>) ->
  List<&2, Line>:
  match src:
    case Nil{}:
      rest
    case h <> t:
      Body{Line.wrap(mode, h)} <> Cell.body(mode, t, rest)

def Notebook.encode(cells: List<&2, Cell>) -> List<&2, Line>:
  match cells:
    case Nil{}:
      Nil{}
    case Cell{+mode, src} <> t:
      Mark{mode} <> Cell.body(mode, src, Notebook.encode(t))

# Lines to cells
# --------------

# Puts one line in front of the result for the lines after it. The result
# is the body lines before the first mark, then the cells.
def Notebook.split.put(line: Line, r: List<&2, String> & List<&2, Cell>) ->
  List<&2, String> & List<&2, Cell>:
  match line:
    case Mark{+mode}:
      (pre, cells) = r
      (Nil{}, Cell{mode, Line.unwrap_all(mode, pre)} <> cells)
    case Body{text}:
      (pre, cells) = r
      (text <> pre, cells)

def Notebook.split(lines: List<&2, Line>) -> List<&2, String> & List<&2, Cell>:
  match lines:
    case Nil{}:
      (Nil{}, Nil{})
    case h <> t:
      Notebook.split.put(h, Notebook.split(t))

# The lines before the first mark are a code cell, unless all are blank.
def Notebook.lead.put(pre: List<&2, String>, cells: List<&2, Cell>) ->
  List<&2, Cell>:
  match pre:
    case Nil{}:
      cells
    case h <> t:
      Cell{Code{}, h <> t} <> cells

def Notebook.lead(r: List<&2, String> & List<&2, Cell>) -> List<&2, Cell>:
  (pre, cells) = r
  Notebook.lead.put(Text.lead(pre), cells)

def Notebook.decode(lines: List<&2, Line>) -> List<&2, Cell>:
  Notebook.lead(Notebook.split(lines))

# Text
# ----

def Mode.read(+rest: String) -> Mode:
  Bool.pick(Mode,
    Bool.or(String.contains(rest, "[markdown]"), String.contains(rest, "[md]")),
    Text{}, Code{})

def Line.read.put(s: String, tail: Maybe<&2, String>) -> Line:
  match tail:
    case None{}:
      Body{s}
    case Some{rest}:
      Mark{Mode.read(rest)}

def Line.read(+s: String) -> Line:
  Line.read.put(s, Text.cut("# %%", s))

def Line.show(line: Line) -> String:
  match line:
    case Mark{Code{}}:
      "# %%"
    case Mark{Text{}}:
      "# %% [markdown]"
    case Body{text}:
      text

def Line.read_all(xs: List<&2, String>) -> List<&2, Line>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Line.read(h) <> Line.read_all(t)

def Line.show_all(xs: List<&2, Line>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Line.show(h) <> Line.show_all(t)

def Cell.trim(cell: Cell) -> Cell:
  match cell:
    case Cell{mode, src}:
      Cell{mode, Text.trail(Text.lead(src))}

def Cell.trim_all(cells: List<&2, Cell>) -> List<&2, Cell>:
  match cells:
    case Nil{}:
      Nil{}
    case h <> t:
      Cell.trim(h) <> Cell.trim_all(t)

def Text.chomp.put(+h: Char, t: String) -> String:
  match t:
    case SNil{}:
      Bool.pick(String, Char.is_eq(h, '\r'), SNil{}, SCon{h, SNil{}})
    case SCon{x, xt}:
      SCon{h, SCon{x, xt}}

# Removes the carriage return of a Windows line end.
def Text.chomp(s: String) -> String:
  match s:
    case SNil{}:
      SNil{}
    case SCon{+h, t}:
      Text.chomp.put(h, Text.chomp(t))

def Text.lines(xs: List<&2, String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Text.chomp(h) <> Text.lines(t)

# The text of a notebook file as cells.
def Notebook.parse(text: String) -> List<&2, Cell>:
  Cell.trim_all(Notebook.decode(Line.read_all(Text.lines(String.lines(text)))))

def Cell.print(cell: Cell) -> String:
  String.join(Line.show_all(Notebook.encode([cell])), "\n")

def Cell.print_all(cells: List<&2, Cell>) -> List<&2, String>:
  match cells:
    case Nil{}:
      Nil{}
    case h <> t:
      Cell.print(h) <> Cell.print_all(t)

# The cells as the text of a notebook file, with a blank line between cells.
def Notebook.print(cells: List<&2, Cell>) -> String:
  String.join(Cell.print_all(cells), "\n\n") ++ "\n"
