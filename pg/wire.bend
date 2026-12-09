# The messages of the PostgreSQL protocol, version 3, as values and as
# bytes. Both directions: a client writes Front and reads Back; a server
# (pgb) reads Front and writes Back. Bytes are a List<&2, U32> with one
# byte in each item. Text is UTF-8.
#
# A message on the wire is a tag byte, the length of the message without
# the tag (4 bytes, most significant first, the length bytes included),
# and the body. The startup message has no tag.

import Base
import ../crypto/crypto.bend as C

# Results
# -------

def Dec(-A: Type) -> Type:
  Result<&2, &1, String, A>

def Dec.pure(-A: Type, x: A) -> Dec(A):
  Done{x}

def Dec.bind(-A: Type, -B: Type, m: Dec(A), f: A -> Dec(B)) -> Dec(B):
  match m:
    case Fail{e}:
      Fail{e}
    case Done{x}:
      f(x)

def Dec.fail(-A: Type, why: String) -> Dec(A):
  Fail{why}

# UTF-8
# -----

def Utf8.char(+c: U32) -> List<&2, U32>:
  Bool.pick(List<&2, U32>, U32.is_lt(c, 128), [c],
    Bool.pick(List<&2, U32>, U32.is_lt(c, 2048),
      [(192 .|. (c >> 6n) : U32), (128 .|. (c .&. 63 : U32) : U32)],
      Bool.pick(List<&2, U32>, U32.is_lt(c, 65536),
        [(224 .|. (c >> 12n) : U32), (128 .|. ((c >> 6n) .&. 63 : U32) : U32),
         (128 .|. (c .&. 63 : U32) : U32)],
        [(240 .|. (c >> 18n) : U32), (128 .|. ((c >> 12n) .&. 63 : U32) : U32),
         (128 .|. ((c >> 6n) .&. 63 : U32) : U32), (128 .|. (c .&. 63 : U32) : U32)])))

# The UTF-8 bytes of a text.
def Utf8.encode(s: String) -> List<&2, U32>:
  match s:
    case SNil{}:
      Nil{}
    case SCon{c, t}:
      List.append(&2, U32, Utf8.char(Char.to_u32(c)), Utf8.encode(t))

def Utf8.need(+b: U32) -> Nat:
  Bool.pick(Nat, U32.is_lt(b, 192), 0n,
    Bool.pick(Nat, U32.is_lt(b, 224), 1n,
      Bool.pick(Nat, U32.is_lt(b, 240), 2n, 3n)))

def Utf8.bits(+b: U32) -> U32:
  Bool.pick(U32, U32.is_lt(b, 192), b,
    Bool.pick(U32, U32.is_lt(b, 224), (b .&. 31 : U32),
      Bool.pick(U32, U32.is_lt(b, 240), (b .&. 15 : U32), (b .&. 7 : U32))))

def Utf8.go(bytes: List<&2, U32>, +need: Nat, +acc: U32) -> String:
  match bytes need:
    case Nil{} _:
      SNil{}
    case +b <> +t 0n:
      +rem = Utf8.need(b)
      +val = Utf8.bits(b)
      Bool.pick(Unit -> String, Nat.is_eq(rem, 0n),
        u => SCon{Char.from_u32(val), Utf8.go(t, 0n, 0)},
        u => Utf8.go(t, rem, val))(Unit{})
    case +b <> +t 1n+p:
      +val = ((acc << 6n : U32) .|. (b .&. 63 : U32) : U32)
      Bool.pick(Unit -> String, Nat.is_eq(p, 0n),
        u => SCon{Char.from_u32(val), Utf8.go(t, 0n, 0)},
        u => Utf8.go(t, p, val))(Unit{})

# The text of UTF-8 bytes.
def Utf8.decode(bytes: List<&2, U32>) -> String:
  Utf8.go(bytes, 0n, 0)

# Writing
# -------

def W.i16(+n: U32) -> List<&2, U32>:
  [((n >> 8n) .&. 255 : U32), (n .&. 255 : U32)]

def W.i32(+n: U32) -> List<&2, U32>:
  C.Bytes.be32(n)

# A C string: the UTF-8 bytes and a zero byte.
def W.cstr(s: String) -> List<&2, U32>:
  List.append(&2, U32, Utf8.encode(s), [0])

# A value of a row or a parameter: its length and its bytes, or -1 for
# NULL.
def W.cell(v: Maybe<&2, List<&2, U32>>) -> List<&2, U32>:
  match v:
    case None{}:
      [255, 255, 255, 255]
    case Some{+b}:
      List.append(&2, U32, W.i32(U32.from_nat(List.length(&2, U32, b))), b)

def W.cells(vs: List<&2, Maybe<&2, List<&2, U32>>>) -> List<&2, U32>:
  match vs:
    case Nil{}:
      Nil{}
    case v <> t:
      List.append(&2, U32, W.cell(v), W.cells(t))

def W.i32s(ns: List<&2, U32>) -> List<&2, U32>:
  match ns:
    case Nil{}:
      Nil{}
    case n <> t:
      List.append(&2, U32, W.i32(n), W.i32s(t))

def W.count(-A: Data, xs: List<&2, A>) -> List<&2, U32>:
  W.i16(U32.from_nat(List.length(&2, A, xs)))

# A tagged message.
def W.frame(tag: U32, +body: List<&2, U32>) -> List<&2, U32>:
  tag <> List.append(&2, U32, W.i32(U32.from_nat(1n+1n+1n+1n+List.length(&2, U32, body))), body)

# Reading
# -------

type Int is Data:
  Int{n: U32, rest: List<&2, U32>}

type Str is Data:
  Str{s: String, rest: List<&2, U32>}

type Raw is Data:
  Raw{bytes: List<&2, U32>, rest: List<&2, U32>}

type Cell is Data:
  Cell{v: Maybe<&2, List<&2, U32>>, rest: List<&2, U32>}

def Int.n(x: Int) -> U32:
  match x:
    case Int{n, rest}:
      n

def Int.rest(x: Int) -> List<&2, U32>:
  match x:
    case Int{n, rest}:
      rest

def Str.s(x: Str) -> String:
  match x:
    case Str{s, rest}:
      s

def Str.rest(x: Str) -> List<&2, U32>:
  match x:
    case Str{s, rest}:
      rest

def Cell.v(x: Cell) -> Maybe<&2, List<&2, U32>>:
  match x:
    case Cell{v, rest}:
      v

def Cell.rest(x: Cell) -> List<&2, U32>:
  match x:
    case Cell{v, rest}:
      rest

def Rd.byte(bs: List<&2, U32>) -> Dec(Int):
  match bs:
    case h <> t:
      Done{Int{h, t}}
    case Nil{}:
      Fail{"the message ends before a byte"}

def Rd.i16(bs: List<&2, U32>) -> Dec(Int):
  match bs:
    case a <> b <> t:
      Done{Int{((a << 8n) .|. b : U32), t}}
    case _:
      Fail{"the message ends before a 16-bit number"}

def Rd.i32(bs: List<&2, U32>) -> Dec(Int):
  match bs:
    case a <> b <> c <> d <> t:
      Done{Int{C.Bytes.word(a, b, c, d), t}}
    case _:
      Fail{"the message ends before a 32-bit number"}

def Raw.cons(h: U32, r: Dec(Raw)) -> Dec(Raw):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Raw{bytes, rest}}:
      Done{Raw{h <> bytes, rest}}

# The bytes before the first zero byte, and the bytes after it.
def Rd.zero(bs: List<&2, U32>) -> Dec(Raw):
  match bs:
    case Nil{}:
      Fail{"a C string has no zero byte at its end"}
    case +h <> +t:
      Bool.pick(Unit -> Dec(Raw), U32.is_eq(h, 0),
        u => Done{Raw{Nil{}, t}},
        u => Raw.cons(h, Rd.zero(t)))(Unit{})

def Rd.cstr.of(r: Dec(Raw)) -> Dec(Str):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Raw{bytes, rest}}:
      Done{Str{Utf8.decode(bytes), rest}}

def Rd.cstr(bs: List<&2, U32>) -> Dec(Str):
  Rd.cstr.of(Rd.zero(bs))

def Rd.take(+n: Nat, +bs: List<&2, U32>) -> Dec(Cell):
  Bool.pick(Dec(Cell), Nat.is_lt(List.length(&2, U32, bs), n),
    Fail{"a value is longer than its message"},
    Done{Cell{Some{List.take(&2, U32, bs, n)}, List.drop(&2, U32, bs, n)}})

def Rd.cell.of(r: Dec(Int)) -> Dec(Cell):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Int{+n, +rest}}:
      Bool.pick(Dec(Cell), U32.is_eq(n, 4294967295), Done{Cell{None{}, rest}},
        Rd.take(U32.to_nat(n), rest))

def Rd.cell(bs: List<&2, U32>) -> Dec(Cell):
  Rd.cell.of(Rd.i32(bs))

# Lists of values
# ---------------

type Cells is Data:
  Cells{vs: List<&2, Maybe<&2, List<&2, U32>>>, rest: List<&2, U32>}

type Ints is Data:
  Ints{ns: List<&2, U32>, rest: List<&2, U32>}

def Cells.cons(v: Maybe<&2, List<&2, U32>>, r: Dec(Cells)) -> Dec(Cells):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Cells{vs, rest}}:
      Done{Cells{v <> vs, rest}}

def Rd.cells.next(c: Dec(Cell),
  more: List<&2, U32> -> Dec(Cells)) -> Dec(Cells):
  match c:
    case Fail{e}:
      Fail{e}
    case Done{Cell{v, rest}}:
      Cells.cons(v, more(rest))

# n values of a row or of the parameters.
def Rd.cells(n: Nat, bs: List<&2, U32>) -> Dec(Cells):
  match n:
    case 0n:
      Done{Cells{Nil{}, bs}}
    case 1n+p:
      Rd.cells.next(Rd.cell(bs), r => Rd.cells(p, r))

def Ints.cons(v: U32, r: Dec(Ints)) -> Dec(Ints):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Ints{ns, rest}}:
      Done{Ints{v <> ns, rest}}

def Rd.ints.next(c: Dec(Int), more: List<&2, U32> -> Dec(Ints)) -> Dec(Ints):
  match c:
    case Fail{e}:
      Fail{e}
    case Done{Int{v, rest}}:
      Ints.cons(v, more(rest))

# n numbers of 32 bits (oids).
def Rd.i32s(n: Nat, bs: List<&2, U32>) -> Dec(Ints):
  match n:
    case 0n:
      Done{Ints{Nil{}, bs}}
    case 1n+p:
      Rd.ints.next(Rd.i32(bs), r => Rd.i32s(p, r))

# n numbers of 16 bits (format codes).
def Rd.i16s(n: Nat, bs: List<&2, U32>) -> Dec(Ints):
  match n:
    case 0n:
      Done{Ints{Nil{}, bs}}
    case 1n+p:
      Rd.ints.next(Rd.i16(bs), r => Rd.i16s(p, r))

# Fields of a row description, and of an error
# ---------------------------------------------

# A column of a result: its name, the oid of its table and its number
# there (0 when it has none), the oid of its type, the size of the type,
# the type modifier, and the format (0 text, 1 binary).
type Field is Data:
  Field{name: String, table: U32, column: U32, kind: U32, size: U32,
    modifier: U32, format: U32}

# A field of an error or a notice: a code byte ('C' SQLSTATE, 'M'
# message, 'S' severity, 'D' detail, ...) and its text.
type Note is Data:
  Note{code: U32, text: String}

# A parameter of the startup message.
type Setting is Data:
  Setting{name: String, value: String}

type Fields is Data:
  Fields{fs: List<&2, Field>, rest: List<&2, U32>}

type Notes is Data:
  Notes{ns: List<&2, Note>, rest: List<&2, U32>}

type Pairs is Data:
  Pairs{ps: List<&2, Setting>, rest: List<&2, U32>}

def W.field(f: Field) -> List<&2, U32>:
  match f:
    case Field{name, table, column, kind, size, modifier, format}:
      List.append(&2, U32, W.cstr(name), List.append(&2, U32, W.i32(table),
        List.append(&2, U32, W.i16(column), List.append(&2, U32, W.i32(kind),
          List.append(&2, U32, W.i16(size), List.append(&2, U32, W.i32(modifier),
            W.i16(format)))))))

def W.fields(fs: List<&2, Field>) -> List<&2, U32>:
  match fs:
    case Nil{}:
      Nil{}
    case f <> t:
      List.append(&2, U32, W.field(f), W.fields(t))

def W.notes(ns: List<&2, Note>) -> List<&2, U32>:
  match ns:
    case Nil{}:
      [0]
    case Note{code, text} <> t:
      code <> List.append(&2, U32, W.cstr(text), W.notes(t))

def W.pairs(ps: List<&2, Setting>) -> List<&2, U32>:
  match ps:
    case Nil{}:
      [0]
    case Setting{name, value} <> t:
      List.append(&2, U32, W.cstr(name), List.append(&2, U32, W.cstr(value), W.pairs(t)))

def Rd.field(bs: List<&2, U32>) -> Dec(Field & List<&2, U32>):
  do Dec<Field & List<&2, U32>>:
    +name : Str <- Rd.cstr(bs)
    +table : Int <- Rd.i32(Str.rest(name))
    +column : Int <- Rd.i16(Int.rest(table))
    +kind : Int <- Rd.i32(Int.rest(column))
    +size : Int <- Rd.i16(Int.rest(kind))
    +modifier : Int <- Rd.i32(Int.rest(size))
    +format : Int <- Rd.i16(Int.rest(modifier))
    return (Field{Str.s(name), Int.n(table), Int.n(column), Int.n(kind), Int.n(size),
      Int.n(modifier), Int.n(format)}, Int.rest(format))

def Fields.cons(f: Field, r: Dec(Fields)) -> Dec(Fields):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Fields{fs, rest}}:
      Done{Fields{f <> fs, rest}}

def Rd.fields.next(c: Dec(Field & List<&2, U32>),
  more: List<&2, U32> -> Dec(Fields)) -> Dec(Fields):
  match c:
    case Fail{e}:
      Fail{e}
    case Done{(f, rest)}:
      Fields.cons(f, more(rest))

def Rd.fields(n: Nat, bs: List<&2, U32>) -> Dec(Fields):
  match n:
    case 0n:
      Done{Fields{Nil{}, bs}}
    case 1n+p:
      Rd.fields.next(Rd.field(bs), r => Rd.fields(p, r))

def Notes.cons(n: Note, r: Dec(Notes)) -> Dec(Notes):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Notes{ns, rest}}:
      Done{Notes{n <> ns, rest}}

def Rd.notes.text(code: U32, s: Dec(Str), more: List<&2, U32> -> Dec(Notes)) ->
  Dec(Notes):
  match s:
    case Fail{e}:
      Fail{e}
    case Done{Str{text, rest}}:
      Notes.cons(Note{code, text}, more(rest))

# The fields of an error up to the zero byte. fuel: a bound on the count.
def Rd.notes(fuel: Nat, bs: List<&2, U32>) -> Dec(Notes):
  match fuel bs:
    case 0n _:
      Fail{"an error has too many fields"}
    case _ Nil{}:
      Fail{"an error has no zero byte at its end"}
    case 1n+p +h <> +t:
      Bool.pick(Unit -> Dec(Notes), U32.is_eq(h, 0),
        u => Done{Notes{Nil{}, t}},
        u => Rd.notes.text(h, Rd.cstr(t), r => Rd.notes(p, r)))(Unit{})

def Pairs.cons(p: Setting, r: Dec(Pairs)) -> Dec(Pairs):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{Pairs{ps, rest}}:
      Done{Pairs{p <> ps, rest}}

def Rd.pairs.value(name: String, s: Dec(Str), more: List<&2, U32> -> Dec(Pairs)) ->
  Dec(Pairs):
  match s:
    case Fail{e}:
      Fail{e}
    case Done{Str{value, rest}}:
      Pairs.cons(Setting{name, value}, more(rest))

def Rd.pairs.name(s: Dec(Str), more: List<&2, U32> -> Dec(Pairs)) -> Dec(Pairs):
  match s:
    case Fail{e}:
      Fail{e}
    case Done{Str{name, rest}}:
      Rd.pairs.value(name, Rd.cstr(rest), more)

# The pairs of the startup message up to the zero byte.
def Rd.pairs(fuel: Nat, bs: List<&2, U32>) -> Dec(Pairs):
  match fuel bs:
    case 0n _:
      Fail{"the startup message has too many parameters"}
    case _ Nil{}:
      Fail{"the startup message has no zero byte at its end"}
    case 1n+p +h <> +t:
      Bool.pick(Unit -> Dec(Pairs), U32.is_eq(h, 0),
        u => Done{Pairs{Nil{}, t}},
        u => Rd.pairs.name(Rd.cstr(h <> t), r => Rd.pairs(p, r)))(Unit{})

def Fields.fs(x: Fields) -> List<&2, Field>:
  match x:
    case Fields{fs, rest}:
      fs

def Cells.vs(x: Cells) -> List<&2, Maybe<&2, List<&2, U32>>>:
  match x:
    case Cells{vs, rest}:
      vs

def Ints.ns(x: Ints) -> List<&2, U32>:
  match x:
    case Ints{ns, rest}:
      ns

def Notes.ns(x: Notes) -> List<&2, Note>:
  match x:
    case Notes{ns, rest}:
      ns

def Pairs.ps(x: Pairs) -> List<&2, Setting>:
  match x:
    case Pairs{ps, rest}:
      ps

# Frames
# ------

# A message: its tag byte and its body.
type Frame is Data:
  Frame{tag: U32, body: List<&2, U32>}

# A frame and the bytes after it.
type Cut is Data:
  Cut{frame: Frame, rest: List<&2, U32>}

def Frame.write(f: Frame) -> List<&2, U32>:
  match f:
    case Frame{tag, body}:
      W.frame(tag, body)

def Frame.cut.body(tag: U32, +len: Nat, +bs: List<&2, U32>) -> Maybe<&2, Cut>:
  Bool.pick(Maybe<&2, Cut>, Nat.is_lt(List.length(&2, U32, bs), len), None{},
    Some{Cut{Frame{tag, List.take(&2, U32, bs, len)}, List.drop(&2, U32, bs, len)}})

# The length of the body from the four length bytes of a frame.
def Frame.size(a: U32, b: U32, c: U32, d: U32) -> Nat:
  Nat.sub(U32.to_nat(C.Bytes.word(a, b, c, d)), 4n)

# The size that the length bytes give, for a list of four bytes.
def Frame.size4(bs: List<&2, U32>) -> Nat:
  match bs:
    case a <> b <> c <> d <> t:
      Frame.size(a, b, c, d)
    case _:
      0n

# The first frame of the bytes. None while it is not complete.
def Frame.cut(bs: List<&2, U32>) -> Maybe<&2, Cut>:
  match bs:
    case tag <> a <> b <> c <> d <> t:
      Frame.cut.body(tag, Frame.size(a, b, c, d), t)
    case _:
      None{}

# The first message of a client has no tag: its frame gets the tag 0.
def Frame.cut.untagged(bs: List<&2, U32>) -> Maybe<&2, Cut>:
  Frame.cut(0 <> bs)

# The startup message: protocol 3.0 and the pairs.
def Startup.write(ps: List<&2, Setting>) -> List<&2, U32>:
  +body = List.append(&2, U32, W.i32(196608), W.pairs(ps))
  List.append(&2, U32, W.i32(U32.from_nat(1n+1n+1n+1n+List.length(&2, U32, body))), body)

# Messages to the server
# ----------------------

type Front is Data:
  Startup{pairs: List<&2, Setting>}
  Password{data: List<&2, U32>}
  Query{sql: String}
  Parse{name: String, sql: String, types: List<&2, U32>}
  Bind{portal: String, statement: String, values: List<&2, Maybe<&2, List<&2, U32>>>}
  Describe{what: U32, name: String}
  Execute{portal: String, limit: U32}
  Release{what: U32, name: String}
  Sync{}
  Flush{}
  Terminate{}

# The bytes of a message to the server. Bind asks for text formats.
def Front.write(m: Front) -> List<&2, U32>:
  match m:
    case Startup{ps}:
      Startup.write(ps)
    case Password{data}:
      W.frame(112, data)
    case Query{sql}:
      W.frame(81, W.cstr(sql))
    case Parse{name, sql, +types}:
      W.frame(80, List.append(&2, U32, W.cstr(name), List.append(&2, U32, W.cstr(sql),
        List.append(&2, U32, W.count(U32, types), W.i32s(types)))))
    case Bind{portal, statement, +values}:
      W.frame(66, List.append(&2, U32, W.cstr(portal), List.append(&2, U32, W.cstr(statement),
        List.append(&2, U32, [0, 0], List.append(&2, U32,
          W.count(Maybe<&2, List<&2, U32>>, values),
          List.append(&2, U32, W.cells(values), [0, 0]))))))
    case Describe{what, name}:
      W.frame(68, what <> W.cstr(name))
    case Execute{portal, limit}:
      W.frame(69, List.append(&2, U32, W.cstr(portal), W.i32(limit)))
    case Release{what, name}:
      W.frame(67, what <> W.cstr(name))
    case Sync{}:
      W.frame(83, Nil{})
    case Flush{}:
      W.frame(72, Nil{})
    case Terminate{}:
      W.frame(88, Nil{})

def Ints.rest(x: Ints) -> List<&2, U32>:
  match x:
    case Ints{ns, rest}:
      rest

def Front.startup(body: List<&2, U32>) -> Dec(Front):
  do Dec<Front>:
    +version : Int <- Rd.i32(body)
    +pairs : Pairs <- Rd.pairs(List.length(&2, U32, Int.rest(version)), Int.rest(version))
    return Startup{Pairs.ps(pairs)}

def Front.query(body: List<&2, U32>) -> Dec(Front):
  do Dec<Front>:
    +sql : Str <- Rd.cstr(body)
    return Query{Str.s(sql)}

def Front.parse(body: List<&2, U32>) -> Dec(Front):
  do Dec<Front>:
    +name : Str <- Rd.cstr(body)
    +sql : Str <- Rd.cstr(Str.rest(name))
    +count : Int <- Rd.i16(Str.rest(sql))
    +types : Ints <- Rd.i32s(U32.to_nat(Int.n(count)), Int.rest(count))
    return Parse{Str.s(name), Str.s(sql), Ints.ns(types)}

# A Bind with its format codes read and dropped: pg asks only for text.
def Front.bind(body: List<&2, U32>) -> Dec(Front):
  do Dec<Front>:
    +portal : Str <- Rd.cstr(body)
    +statement : Str <- Rd.cstr(Str.rest(portal))
    +nformats : Int <- Rd.i16(Str.rest(statement))
    +formats : Ints <- Rd.i16s(U32.to_nat(Int.n(nformats)), Int.rest(nformats))
    +count : Int <- Rd.i16(Ints.rest(formats))
    +values : Cells <- Rd.cells(U32.to_nat(Int.n(count)), Int.rest(count))
    return Bind{Str.s(portal), Str.s(statement), Cells.vs(values)}

def Front.named(+tag: U32, body: List<&2, U32>) -> Dec(Front):
  do Dec<Front>:
    +what : Int <- Rd.byte(body)
    +name : Str <- Rd.cstr(Int.rest(what))
    return Bool.pick(Front, U32.is_eq(tag, 68), Describe{Int.n(what), Str.s(name)},
      Release{Int.n(what), Str.s(name)})

def Front.execute(body: List<&2, U32>) -> Dec(Front):
  do Dec<Front>:
    +portal : Str <- Rd.cstr(body)
    +limit : Int <- Rd.i32(Str.rest(portal))
    return Execute{Str.s(portal), Int.n(limit)}

# The message of a frame from a client. The first message of a
# connection is a startup (tag 0, see Frame.cut.untagged).
def Front.read(f: Frame) -> Dec(Front):
  match f:
    case Frame{+tag, +body}:
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 0), u => Front.startup(body),
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 112), u => Done{Password{body}},
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 81), u => Front.query(body),
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 80), u => Front.parse(body),
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 66), u => Front.bind(body),
      Bool.pick(Unit -> Dec(Front), Bool.or(U32.is_eq(tag, 68), U32.is_eq(tag, 67)),
        u => Front.named(tag, body),
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 69), u => Front.execute(body),
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 83), u => Done{Sync{}},
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 72), u => Done{Flush{}},
      Bool.pick(Unit -> Dec(Front), U32.is_eq(tag, 88), u => Done{Terminate{}},
        u => Fail{"a message from the client has an unknown tag: " ++ U32.show(tag)}))))))))))(Unit{})

# Messages from the server
# ------------------------

type Back is Data:
  Auth{code: U32, data: List<&2, U32>}
  Status{name: String, value: String}
  BackendKey{pid: U32, secret: U32}
  Idle{state: U32}
  Rows{fields: List<&2, Field>}
  Row{values: List<&2, Maybe<&2, List<&2, U32>>>}
  Complete{tag: String}
  Error{notes: List<&2, Note>}
  Notice{notes: List<&2, Note>}
  EmptyQuery{}
  Parsed{}
  Bound{}
  Closed{}
  NoData{}
  Suspended{}
  Params{types: List<&2, U32>}
  Notify{pid: U32, channel: String, payload: String}
  Other{tag: U32, body: List<&2, U32>}

# The bytes of a message from the server.
def Back.write(m: Back) -> List<&2, U32>:
  match m:
    case Auth{code, data}:
      W.frame(82, List.append(&2, U32, W.i32(code), data))
    case Status{name, value}:
      W.frame(83, List.append(&2, U32, W.cstr(name), W.cstr(value)))
    case BackendKey{pid, secret}:
      W.frame(75, List.append(&2, U32, W.i32(pid), W.i32(secret)))
    case Idle{state}:
      W.frame(90, [state])
    case Rows{+fields}:
      W.frame(84, List.append(&2, U32, W.count(Field, fields), W.fields(fields)))
    case Row{+values}:
      W.frame(68, List.append(&2, U32, W.count(Maybe<&2, List<&2, U32>>, values), W.cells(values)))
    case Complete{tag}:
      W.frame(67, W.cstr(tag))
    case Error{notes}:
      W.frame(69, W.notes(notes))
    case Notice{notes}:
      W.frame(78, W.notes(notes))
    case EmptyQuery{}:
      W.frame(73, Nil{})
    case Parsed{}:
      W.frame(49, Nil{})
    case Bound{}:
      W.frame(50, Nil{})
    case Closed{}:
      W.frame(51, Nil{})
    case NoData{}:
      W.frame(110, Nil{})
    case Suspended{}:
      W.frame(115, Nil{})
    case Params{+types}:
      W.frame(116, List.append(&2, U32, W.count(U32, types), W.i32s(types)))
    case Notify{pid, channel, payload}:
      W.frame(65, List.append(&2, U32, W.i32(pid), List.append(&2, U32, W.cstr(channel), W.cstr(payload))))
    case Other{tag, body}:
      W.frame(tag, body)

def Back.status(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +name : Str <- Rd.cstr(body)
    +value : Str <- Rd.cstr(Str.rest(name))
    return Status{Str.s(name), Str.s(value)}

def Back.key(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +pid : Int <- Rd.i32(body)
    +secret : Int <- Rd.i32(Int.rest(pid))
    return BackendKey{Int.n(pid), Int.n(secret)}

def Back.auth(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +code : Int <- Rd.i32(body)
    return Auth{Int.n(code), Int.rest(code)}

def Back.ready(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +state : Int <- Rd.byte(body)
    return Idle{Int.n(state)}

def Back.rows(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +count : Int <- Rd.i16(body)
    +fields : Fields <- Rd.fields(U32.to_nat(Int.n(count)), Int.rest(count))
    return Rows{Fields.fs(fields)}

def Back.row(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +count : Int <- Rd.i16(body)
    +cells : Cells <- Rd.cells(U32.to_nat(Int.n(count)), Int.rest(count))
    return Row{Cells.vs(cells)}

def Back.complete(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +tag : Str <- Rd.cstr(body)
    return Complete{Str.s(tag)}

def Back.notes(+body: List<&2, U32>) -> Dec(List<&2, Note>):
  do Dec<List<&2, Note>>:
    +notes : Notes <- Rd.notes(List.length(&2, U32, body), body)
    return Notes.ns(notes)

def Back.params(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +count : Int <- Rd.i16(body)
    +types : Ints <- Rd.i32s(U32.to_nat(Int.n(count)), Int.rest(count))
    return Params{Ints.ns(types)}

def Back.notify(body: List<&2, U32>) -> Dec(Back):
  do Dec<Back>:
    +pid : Int <- Rd.i32(body)
    +channel : Str <- Rd.cstr(Int.rest(pid))
    +payload : Str <- Rd.cstr(Str.rest(channel))
    return Notify{Int.n(pid), Str.s(channel), Str.s(payload)}

def Back.error(notes: Dec(List<&2, Note>)) -> Dec(Back):
  do Dec<Back>:
    ns : List<&2, Note> <- notes
    return Error{ns}

def Back.notice(notes: Dec(List<&2, Note>)) -> Dec(Back):
  do Dec<Back>:
    ns : List<&2, Note> <- notes
    return Notice{ns}

# A message with no body, or Other.
def Back.plain(+tag: U32, body: List<&2, U32>) -> Back:
  Bool.pick(Back, U32.is_eq(tag, 73), EmptyQuery{},
  Bool.pick(Back, U32.is_eq(tag, 49), Parsed{},
  Bool.pick(Back, U32.is_eq(tag, 50), Bound{},
  Bool.pick(Back, U32.is_eq(tag, 51), Closed{},
  Bool.pick(Back, U32.is_eq(tag, 110), NoData{},
  Bool.pick(Back, U32.is_eq(tag, 115), Suspended{}, Other{tag, body}))))))

# The message of a frame from the server. A tag that this package does not
# know gives Other.
def Back.read(f: Frame) -> Dec(Back):
  match f:
    case Frame{+tag, +body}:
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 82), u => Back.auth(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 83), u => Back.status(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 75), u => Back.key(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 90), u => Back.ready(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 84), u => Back.rows(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 68), u => Back.row(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 67), u => Back.complete(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 69), u => Back.error(Back.notes(body)),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 78), u => Back.notice(Back.notes(body)),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 116), u => Back.params(body),
      Bool.pick(Unit -> Dec(Back), U32.is_eq(tag, 65), u => Back.notify(body),
        u => Done{Back.plain(tag, body)})))))))))))(Unit{})

# The text of the note with the code, or empty.
def Note.find(ns: List<&2, Note>, +code: U32) -> String:
  match ns:
    case Nil{}:
      ""
    case Note{c, text} <> t:
      Bool.pick(String, U32.is_eq(c, code), text, Note.find(t, code))
