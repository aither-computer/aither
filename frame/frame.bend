# Frames: tables of data with named columns, read from CSV.
#
# A frame holds a count of rows and a list of columns. A column has a
# name and one value for each row. A column holds numbers (F32) when each
# of its fields is a number, and text when not.
#
#   do Try<T.Tensor>:
#     f : Frame <- Frame.read("a,b,name\n1,2,x\n3,4,y\n")
#     g : Frame <- Frame.select(f, ["a", "b"])
#     Frame.tensor(g)
#
# Frame.load reads a file in IO. The other functions are pure.

import Base
import ./csv.bend as C
import ../tensor/tensor.bend as T

type Column is Data:
  Num{name: String, values: List<&2, F32>}
  Text{name: String, values: List<&2, String>}

type Frame is Data:
  Frame{count: Nat, columns: List<&2, Column>}

type Error is Data:
  NoHeader{}
  Width{line: Nat, want: Nat, got: Nat}
  Missing{name: String}
  NotNum{name: String}
  NotText{name: String}
  NoFile{path: String}
  Shape{message: String}

# Results
# -------

# The result of an operation that can fail. It is a monad: use it in a
# `do Try<A>:` block.
def Try(-A: Type) -> Type:
  Result<&2, &1, Error, A>

def Try.pure(-A: Type, x: A) -> Try(A):
  Done{x}

def Try.bind(-A: Type, -B: Type, m: Try(A), f: A -> Try(B)) -> Try(B):
  match m:
    case Fail{e}:
      Fail{e}
    case Done{x}:
      f(x)

# Lists of text
# -------------

def Strs.head(xs: List<&2, String>) -> String:
  match xs:
    case Nil{}:
      ""
    case h <> t:
      h

# The first field of each row. A row with no fields gives "".
def Strs.heads(rows: List<&2, List<&2, String>>) -> List<&2, String>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      Strs.head(h) <> Strs.heads(t)

def Strs.tails(rows: List<&2, List<&2, String>>) ->
  List<&2, List<&2, String>>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      List.tail(&2, String, h) <> Strs.tails(t)

# The place of x in xs, or the length of xs when x is not in it.
def Strs.index(xs: List<&2, String>, +x: String, +n: U32) -> U32:
  match xs:
    case Nil{}:
      n
    case h <> t:
      Bool.pick(Unit -> U32, String.eq(h, x),
        u => n,
        u => Strs.index(t, x, (n + 1 : U32)))(Unit{})

def Strs.has(xs: List<&2, String>, +x: String) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case h <> t:
      Bool.or(String.eq(h, x), Strs.has(t, x))

# The values of xs, each one time, in the order of their first place.
def Strs.distinct(xs: List<&2, String>, +seen: List<&2, String>) ->
  List<&2, String>:
  match xs:
    case Nil{}:
      seen
    case +h <> t:
      Strs.distinct(t, Bool.pick(List<&2, String>, Strs.has(seen, h), seen,
        List.append(&2, String, seen, [h])))

def Strs.pad(+s: String, +n: Nat) -> String:
  s ++ String.repeat(" ", Nat.sub(n, String.length(s)))

def Strs.wide(xs: List<&2, String>, n: Nat) -> Nat:
  match xs:
    case Nil{}:
      n
    case h <> t:
      Strs.wide(t, Nat.max(n, String.length(h)))

# Columns
# -------

# The numbers of fields that are all numbers.
def Nums.of(xs: List<&2, String>) -> List<&2, F32>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Maybe.default(&2, F32, F32.read(h), 0.0) <> Nums.of(t)

def Nums.show(xs: List<&2, F32>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      F32.show(h) <> Nums.show(t)

# True when each field is a number.
def Nums.all(xs: List<&2, String>) -> Bool:
  match xs:
    case Nil{}:
      True{}
    case h <> t:
      Bool.and(Maybe.is_some(&2, F32, F32.read(h)), Nums.all(t))

def Column.of.put(ok: Bool, name: String, xs: List<&2, String>) -> Column:
  match ok:
    case True{}:
      Num{name, Nums.of(xs)}
    case False{}:
      Text{name, xs}

# A column of numbers when each field is a number, of text when not.
def Column.of(name: String, +xs: List<&2, String>) -> Column:
  Column.of.put(Nums.all(xs), name, xs)

def Column.name(c: Column) -> String:
  match c:
    case Num{name, values}:
      name
    case Text{name, values}:
      name

def Column.size(c: Column) -> Nat:
  match c:
    case Num{name, values}:
      List.length(&2, F32, values)
    case Text{name, values}:
      List.length(&2, String, values)

def Column.head(c: Column, +n: Nat) -> Column:
  match c:
    case Num{name, values}:
      Num{name, List.take(&2, F32, values, n)}
    case Text{name, values}:
      Text{name, List.take(&2, String, values, n)}

# The values as text.
def Column.texts(c: Column) -> List<&2, String>:
  match c:
    case Num{name, values}:
      Nums.show(values)
    case Text{name, values}:
      values

def Column.is_num(c: Column) -> Bool:
  match c:
    case Num{name, values}:
      True{}
    case Text{name, values}:
      False{}

def Cols.names(cs: List<&2, Column>) -> List<&2, String>:
  match cs:
    case Nil{}:
      Nil{}
    case h <> t:
      Column.name(h) <> Cols.names(t)

def Cols.texts(cs: List<&2, Column>) -> List<&2, List<&2, String>>:
  match cs:
    case Nil{}:
      Nil{}
    case h <> t:
      Column.texts(h) <> Cols.texts(t)

def Cols.head(cs: List<&2, Column>, +n: Nat) -> List<&2, Column>:
  match cs:
    case Nil{}:
      Nil{}
    case h <> t:
      Column.head(h, n) <> Cols.head(t, n)

# True when each column has n values.
def Cols.fit(cs: List<&2, Column>, +n: Nat) -> Bool:
  match cs:
    case Nil{}:
      True{}
    case h <> t:
      Bool.and(Nat.is_eq(Column.size(h), n), Cols.fit(t, n))

# One column for each name, from the fields of the rows in turn.
def Cols.of(names: List<&2, String>, +rows: List<&2, List<&2, String>>) ->
  List<&2, Column>:
  match names:
    case Nil{}:
      Nil{}
    case n <> t:
      Column.of(n, Strs.heads(rows)) <> Cols.of(t, Strs.tails(rows))

def Cols.find(cs: List<&2, Column>, +name: String) -> Maybe<&2, Column>:
  match cs:
    case Nil{}:
      None{}
    case +h <> t:
      Bool.pick(Unit -> Maybe<&2, Column>, String.eq(Column.name(h), name),
        u => Some{h},
        u => Cols.find(t, name))(Unit{})

# Frames
# ------

# The frame of the rows under a header.
def Frame.build(names: List<&2, String>, +rows: List<&2, List<&2, String>>) ->
  Frame:
  Frame{List.length(&2, List<&2, String>, rows), Cols.of(names, rows)}

# The rows that have fields. An empty line gives a row with no fields.
def Rows.full(rows: List<&2, List<&2, String>>) -> List<&2, List<&2, String>>:
  match rows:
    case Nil{}:
      Nil{}
    case Nil{} <> t:
      Rows.full(t)
    case (f <> fs) <> t:
      (f <> fs) <> Rows.full(t)

def Rows.check.put(ok: Bool, +line: Nat, +want: Nat, +got: Nat,
  rest: Maybe<&2, Error>) -> Maybe<&2, Error>:
  match ok:
    case True{}:
      rest
    case False{}:
      Some{Width{line, want, got}}

# The first row with fields that does not have want fields. line: the
# line of the first row in the file.
def Rows.check(rows: List<&2, List<&2, String>>, +want: Nat, +line: Nat) ->
  Maybe<&2, Error>:
  match rows:
    case Nil{}:
      None{}
    case Nil{} <> t:
      Rows.check(t, want, 1n+line)
    case (+f <> +fs) <> t:
      +got = List.length(&2, String, f <> fs)
      Rows.check.put(Nat.is_eq(got, want), line, want, got,
        Rows.check(t, want, 1n+line))

def Frame.of.put(bad: Maybe<&2, Error>, names: List<&2, String>,
  rows: List<&2, List<&2, String>>) -> Try(Frame):
  match bad:
    case Some{e}:
      Fail{e}
    case None{}:
      Done{Frame.build(names, Rows.full(rows))}

# The frame of CSV rows: the first row is the header. Each other row must
# have one field for each name.
def Frame.of(rows: List<&2, List<&2, String>>) -> Try(Frame):
  match rows:
    case Nil{}:
      Fail{NoHeader{}}
    case +names <> +body:
      Frame.of.put(Rows.check(body, List.length(&2, String, names), 2n),
        names, body)

# The frame of a CSV text.
def Frame.read(text: String) -> Try(Frame):
  Frame.of(C.Csv.decode(text))

def Frame.count(f: Frame) -> Nat:
  match f:
    case Frame{count, columns}:
      count

def Frame.columns(f: Frame) -> List<&2, Column>:
  match f:
    case Frame{count, columns}:
      columns

def Frame.names(f: Frame) -> List<&2, String>:
  Cols.names(Frame.columns(f))

def Frame.width(f: Frame) -> Nat:
  List.length(&2, Column, Frame.columns(f))

# True when each column has one value for each row.
def Frame.valid(f: Frame) -> Bool:
  match f:
    case Frame{count, columns}:
      Cols.fit(columns, count)

def Frame.column.put(+name: String, m: Maybe<&2, Column>) -> Try(Column):
  match m:
    case None{}:
      Fail{Missing{name}}
    case Some{c}:
      Done{c}

# The column with this name.
def Frame.column(f: Frame, +name: String) -> Try(Column):
  Frame.column.put(name, Cols.find(Frame.columns(f), name))

def Frame.select.go(+cs: List<&2, Column>, names: List<&2, String>) ->
  Try(List<&2, Column>):
  match names:
    case Nil{}:
      Done{Nil{}}
    case +n <> t:
      do Try<List<&2, Column>>:
        c : Column <- Frame.column.put(n, Cols.find(cs, n))
        rest : List<&2, Column> <- Frame.select.go(cs, t)
        return c <> rest

# A frame with these columns, in this order.
def Frame.select(f: Frame, names: List<&2, String>) -> Try(Frame):
  match f:
    case Frame{count, columns}:
      do Try<Frame>:
        cs : List<&2, Column> <- Frame.select.go(columns, names)
        return Frame{count, cs}

# A frame with the number columns only.
def Frame.nums(f: Frame) -> Frame:
  match f:
    case Frame{count, columns}:
      Frame{count, List.filter(~Column, ~Column.is_num, columns)}

# The first n rows.
def Frame.head(f: Frame, +n: Nat) -> Frame:
  match f:
    case Frame{count, columns}:
      Frame{Nat.min(count, n), Cols.head(columns, n)}

# Tensors
# -------

def Frame.nums.go(cs: List<&2, Column>) -> Try(List<&2, List<&2, F32>>):
  match cs:
    case Nil{}:
      Done{Nil{}}
    case Num{name, values} <> t:
      do Try<List<&2, List<&2, F32>>>:
        rest : List<&2, List<&2, F32>> <- Frame.nums.go(t)
        return values <> rest
    case Text{name, values} <> t:
      Fail{NotNum{name}}

def Frame.tensor.of(r: T.Try(T.Tensor)) -> Try(T.Tensor):
  match r:
    case Fail{e}:
      Fail{Shape{T.Error.show(e)}}
    case Done{t}:
      Done{t}

# The numbers as a matrix with one row for each row of the frame. Each
# column must hold numbers.
def Frame.tensor(f: Frame) -> Try(T.Tensor):
  match f:
    case Frame{+count, columns}:
      do Try<T.Tensor>:
        +cs : List<&2, List<&2, F32>> <- Frame.nums.go(columns)
        +width : Nat = List.length(&2, List<&2, F32>, cs)
        Frame.tensor.of(T.Tensor.new([count, width],
          T.Rows.flat(T.Rows.transpose(count, cs))))

# Classes
# -------

# The classes of a text column: the class names, in the order of their
# first row, and the class number of each row.
type Codes is Data:
  Codes{names: List<&2, String>, ids: List<&2, U32>}

def Codes.ids(+names: List<&2, String>, xs: List<&2, String>) ->
  List<&2, U32>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Strs.index(names, h, 0) <> Codes.ids(names, t)

def Codes.of(+xs: List<&2, String>) -> Codes:
  +names = Strs.distinct(xs, Nil{})
  Codes{names, Codes.ids(names, xs)}

def Codes.names(c: Codes) -> List<&2, String>:
  match c:
    case Codes{names, ids}:
      names

def Codes.list(c: Codes) -> List<&2, U32>:
  match c:
    case Codes{names, ids}:
      ids

def Frame.codes.of(c: Column) -> Try(Codes):
  match c:
    case Num{name, values}:
      Fail{NotText{name}}
    case Text{name, values}:
      Done{Codes.of(values)}

# The class numbers of the text column with this name.
def Frame.codes(f: Frame, +name: String) -> Try(Codes):
  do Try<Codes>:
    c : Column <- Frame.column(f, name)
    Frame.codes.of(c)

# Files
# -----

# The result of an effect that can fail.
def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

def Frame.load.text(+path: String, res: Res(String)) -> Try(Frame):
  match res:
    case Fail{e}:
      Fail{NoFile{path}}
    case Done{text}:
      Frame.read(text)

def Frame.load.read(+path: String, r: File & Res(String)) -> IO(Try(Frame)):
  (file, res) = r
  IO.bind(Unit, Try(Frame), File.close(file),
    u => IO.pure(Try(Frame), Frame.load.text(path, res)))

def Frame.load.open(+path: String, res: Res(File)) -> IO(Try(Frame)):
  match res:
    case Fail{e}:
      IO.pure(Try(Frame), Fail{NoFile{path}})
    case Done{file}:
      IO.bind(File & Res(String), Try(Frame), File.read(file, 268435456),
        r => Frame.load.read(path, r))

# The frame of a CSV file. A path that is not absolute starts at the
# directory where the program runs.
def Frame.load(+path: String) -> IO(Try(Frame)):
  IO.bind(Res(File), Try(Frame), File.open(path, "r"),
    res => Frame.load.open(path, res))

# Text
# ----

def Frame.show.cells(widths: List<&2, Nat>, row: List<&2, String>) ->
  String:
  match widths row:
    case w <> wt h <> t:
      Strs.pad(h, w) ++ "  " ++ Frame.show.cells(wt, t)
    case _ _:
      ""

def Frame.show.rows(+widths: List<&2, Nat>, n: Nat,
  +cols: List<&2, List<&2, String>>) -> List<&2, String>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      String.trim_end(Frame.show.cells(widths, Strs.heads(cols))) <>
        Frame.show.rows(widths, p, Strs.tails(cols))

def Frame.show.widths(names: List<&2, String>,
  cols: List<&2, List<&2, String>>) -> List<&2, Nat>:
  match names cols:
    case n <> nt c <> ct:
      Strs.wide(c, String.length(n)) <> Frame.show.widths(nt, ct)
    case _ _:
      Nil{}

# The frame as a table of text: a line for the names, then a line for
# each row.
def Frame.show(f: Frame) -> String:
  match f:
    case Frame{+count, +columns}:
      +names = Cols.names(columns)
      +cols = Cols.texts(columns)
      +widths = Frame.show.widths(names, cols)
      String.join(String.trim_end(Frame.show.cells(widths, names)) <>
        Frame.show.rows(widths, count, cols), "\n") ++ "\n" ++
        Nat.show(count) ++ " rows, " ++
        Nat.show(List.length(&2, Column, columns)) ++ " columns"

def Error.show(e: Error) -> String:
  match e:
    case NoHeader{}:
      "the CSV text has no header line"
    case Width{line, want, got}:
      "line " ++ Nat.show(line) ++ " has " ++ Nat.show(got) ++
        " fields, but the header has " ++ Nat.show(want)
    case Missing{name}:
      "the frame has no column " ++ name
    case NotNum{name}:
      "the column " ++ name ++ " does not hold numbers"
    case NotText{name}:
      "the column " ++ name ++ " does not hold text"
    case NoFile{path}:
      "the file " ++ path ++ " cannot be read"
    case Shape{message}:
      message

# The text of a result: the frame, or the error.
def Try.show(r: Try(Frame)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ Error.show(e)
    case Done{f}:
      Frame.show(f)
