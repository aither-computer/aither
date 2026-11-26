# CSV: rows of text fields, from text and to text.
#
# The parser reads fields with no quotes, quoted fields with a doubled
# quote inside, and lines that end in "\n" or "\r\n". It is pure and it
# always gives rows: a quote that does not close ends at the end of the
# text.
#
#   Csv.decode("a,b\n1,2\n") == [["a", "b"], ["1", "2"]]
#
# The parser is one structural recursion over the tokens of the text. It
# builds the rows from the end: each step adds its character to the first
# field of the first row of the rows that follow. This form makes the law
# decode(encode(rows)) == rows simple to prove.

import Base

# Tokens
# ------

# The class of a character, for the parser.
type Class is Data:
  Quote{}
  Comma{}
  Line{}
  Ret{}
  Other{}

def Class.put(q: Bool, c: Bool, l: Bool, r: Bool) -> Class:
  match q c l r:
    case True{} _ _ _:
      Quote{}
    case False{} True{} _ _:
      Comma{}
    case False{} False{} True{} _:
      Line{}
    case False{} False{} False{} True{}:
      Ret{}
    case False{} False{} False{} False{}:
      Other{}

def Class.of(+h: Char) -> Class:
  Class.put(Char.is_eq(h, '"'), Char.is_eq(h, ','), Char.is_eq(h, '\n'),
    Char.is_eq(h, '\r'))

type Tok is Data:
  Tok{class: Class, char: Char}

def Csv.tokens(s: String) -> List<&2, Tok>:
  match s:
    case SNil{}:
      Nil{}
    case SCon{+h, t}:
      Tok{Class.of(h), h} <> Csv.tokens(t)

# Rows
# ----

# The rows of a table, as text. A row is a list of fields.
def Row() -> Data:
  List<&2, String>

def Rows() -> Data:
  List<&2, List<&2, String>>

# c at the start of the first field of the first row.
def Rows.push.row(c: Char, r: Row()) -> Row():
  match r:
    case Nil{}:
      [SCon{c, SNil{}}]
    case f <> fs:
      SCon{c, f} <> fs

def Rows.push(c: Char, rows: Rows()) -> Rows():
  match rows:
    case Nil{}:
      [[SCon{c, SNil{}}]]
    case r <> rs:
      Rows.push.row(c, r) <> rs

# The characters of s, in order, at the start of the first field.
def Rows.pushs(s: String, rows: Rows()) -> Rows():
  match s:
    case SNil{}:
      rows
    case SCon{h, t}:
      Rows.push(h, Rows.pushs(t, rows))

# An empty field at the start of the first row.
def Rows.field(rows: Rows()) -> Rows():
  match rows:
    case Nil{}:
      [[SNil{}]]
    case r <> rs:
      (SNil{} <> r) <> rs

# The parser
# ----------

# Start: at the start of a line. Fresh: after a comma. Bare: in a field
# with no quotes. Quoted: in a quoted field. After: after a quote in a
# quoted field.
type State is Data:
  Start{}
  Fresh{}
  Bare{}
  Quoted{}
  After{}

def Csv.parse(toks: List<&2, Tok>, state: State) -> Rows():
  match toks state:
    case Nil{} Start{}:
      Nil{}
    case Nil{} _:
      [[SNil{}]]
    case Tok{Line{}, c} <> t Start{}:
      Nil{} <> Csv.parse(t, Start{})
    case Tok{Quote{}, c} <> t Start{}:
      Csv.parse(t, Quoted{})
    case Tok{Comma{}, c} <> t Start{}:
      Rows.field(Csv.parse(t, Fresh{}))
    case Tok{Ret{}, c} <> t Start{}:
      Csv.parse(t, Start{})
    case Tok{Other{}, c} <> t Start{}:
      Rows.push(c, Csv.parse(t, Bare{}))
    case Tok{Line{}, c} <> t Fresh{}:
      [SNil{}] <> Csv.parse(t, Start{})
    case Tok{Quote{}, c} <> t Fresh{}:
      Csv.parse(t, Quoted{})
    case Tok{Comma{}, c} <> t Fresh{}:
      Rows.field(Csv.parse(t, Fresh{}))
    case Tok{Ret{}, c} <> t Fresh{}:
      Csv.parse(t, Fresh{})
    case Tok{Other{}, c} <> t Fresh{}:
      Rows.push(c, Csv.parse(t, Bare{}))
    case Tok{Line{}, c} <> t Bare{}:
      [SNil{}] <> Csv.parse(t, Start{})
    case Tok{Quote{}, c} <> t Bare{}:
      Rows.push(c, Csv.parse(t, Bare{}))
    case Tok{Comma{}, c} <> t Bare{}:
      Rows.field(Csv.parse(t, Fresh{}))
    case Tok{Ret{}, c} <> t Bare{}:
      Csv.parse(t, Bare{})
    case Tok{Other{}, c} <> t Bare{}:
      Rows.push(c, Csv.parse(t, Bare{}))
    case Tok{Quote{}, c} <> t Quoted{}:
      Csv.parse(t, After{})
    case Tok{_, c} <> t Quoted{}:
      Rows.push(c, Csv.parse(t, Quoted{}))
    case Tok{Line{}, c} <> t After{}:
      [SNil{}] <> Csv.parse(t, Start{})
    case Tok{Quote{}, c} <> t After{}:
      Rows.push(c, Csv.parse(t, Quoted{}))
    case Tok{Comma{}, c} <> t After{}:
      Rows.field(Csv.parse(t, Fresh{}))
    case Tok{Ret{}, c} <> t After{}:
      Csv.parse(t, After{})
    case Tok{Other{}, c} <> t After{}:
      Rows.push(c, Csv.parse(t, Bare{}))

# The rows of a CSV text. An empty line gives a row with no fields.
def Csv.decode(s: String) -> Rows():
  Csv.parse(Csv.tokens(s), Start{})

# The printer
# -----------
#
# The printer puts each field in quotes, so that each text comes back as
# it was. Each row ends with "\n".

def Csv.esc.put(k: Class, +h: Char, rest: String) -> String:
  match k:
    case Quote{}:
      SCon{h, SCon{h, rest}}
    case Comma{}:
      SCon{h, rest}
    case Line{}:
      SCon{h, rest}
    case Ret{}:
      SCon{h, rest}
    case Other{}:
      SCon{h, rest}

# The field s with each quote doubled, then rest.
def Csv.esc(s: String, rest: String) -> String:
  match s:
    case SNil{}:
      rest
    case SCon{+h, t}:
      Csv.esc.put(Class.of(h), h, Csv.esc(t, rest))

def Csv.put_field(f: String, rest: String) -> String:
  SCon{'"', Csv.esc(f, SCon{'"', rest})}

# The fields after the first one, then the end of the line, then rest.
def Csv.put_after(fs: Row(), rest: String) -> String:
  match fs:
    case Nil{}:
      SCon{'\n', rest}
    case f <> t:
      SCon{',', Csv.put_field(f, Csv.put_after(t, rest))}

def Csv.put_row(r: Row(), rest: String) -> String:
  match r:
    case Nil{}:
      SCon{'\n', rest}
    case f <> fs:
      Csv.put_field(f, Csv.put_after(fs, rest))

# The CSV text of the rows.
def Csv.encode(rows: Rows()) -> String:
  match rows:
    case Nil{}:
      SNil{}
    case r <> rs:
      Csv.put_row(r, Csv.encode(rs))
