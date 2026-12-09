# HTTP/1.1 for the servers of aither (notebook, console, serve): a request
# from the bytes of a socket, and the text of a response. The connection
# closes after each response.

import Base

# Text
# ----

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

def Text.chomp.put(+h: Char, t: String) -> String:
  match t:
    case SNil{}:
      Bool.pick(String, Char.is_eq(h, '\r'), SNil{}, SCon{h, SNil{}})
    case SCon{x, xt}:
      SCon{h, SCon{x, xt}}

# Removes the carriage return of a line end.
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

type Request is Data:
  Request{method: String, path: String, query: String, body: String}

# What the bytes that came so far are.
type Parse is Data:
  More{}
  Bad{}
  Full{req: Request}

# The bytes before and after the blank line that ends the head.
type Cut is Data:
  Cut{head: List<&2, U32>, body: List<&2, U32>}

# UTF-8
# -----

# The count of bytes that follow the first byte b of a character.
def Utf8.need(+b: U32) -> Nat:
  Bool.pick(Nat, U32.is_lt(b, 192), 0n,
    Bool.pick(Nat, U32.is_lt(b, 224), 1n,
      Bool.pick(Nat, U32.is_lt(b, 240), 2n, 3n)))

# The bits of the character that its first byte b holds.
def Utf8.bits(+b: U32) -> U32:
  Bool.pick(U32, U32.is_lt(b, 192), b,
    Bool.pick(U32, U32.is_lt(b, 224), (b .&. 31 : U32),
      Bool.pick(U32, U32.is_lt(b, 240), (b .&. 15 : U32), (b .&. 7 : U32))))

# need: the count of bytes that the current character still wants.
# acc: the bits of the current character.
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

# The text that the UTF-8 bytes hold.
def Utf8.decode(bytes: List<&2, U32>) -> String:
  Utf8.go(bytes, 0n, 0)

# Requests
# --------

# How much of CR LF CR LF is seen after byte b, when seen was seen before.
def Http.cut.next(+seen: Nat, +b: U32) -> Nat:
  Bool.pick(Nat,
    U32.is_eq(b, Bool.pick(U32, Nat.is_eq(Nat.mod(seen, 2n), 0n), 13, 10)),
    1n+seen,
    Bool.pick(Nat, U32.is_eq(b, 13), 1n, 0n))

# The head and the body of a request. None while the head is not complete.
def Http.cut(bytes: List<&2, U32>, +seen: Nat, +acc: List<&2, U32>) ->
  Maybe<&2, Cut>:
  match bytes:
    case Nil{}:
      None{}
    case +b <> +t:
      +next = Http.cut.next(seen, b)
      Bool.pick(Unit -> Maybe<&2, Cut>, Nat.is_eq(next, 4n),
        u => Some{Cut{List.reverse(&2, U32, acc), t}},
        u => Http.cut(t, next, b <> acc))(Unit{})

def Http.ascii(bytes: List<&2, U32>) -> String:
  match bytes:
    case Nil{}:
      SNil{}
    case h <> t:
      SCon{Char.from_u32(h), Http.ascii(t)}

def Http.length.put(hit: Maybe<&2, String>, rest: Nat) -> Nat:
  match hit:
    case None{}:
      rest
    case Some{value}:
      Maybe.default(&2, Nat, Nat.read(String.trim(value)), 0n)

# The length of the body, from the lines of the head.
def Http.length(lines: List<&2, String>) -> Nat:
  match lines:
    case Nil{}:
      0n
    case h <> t:
      Http.length.put(Text.cut("content-length:", String.to_lower(h)),
        Http.length(t))

def Http.request.target(method: String, parts: List<&2, String>,
  body: String) -> Parse:
  match parts:
    case Nil{}:
      Bad{}
    case path <> Nil{}:
      Full{Request{method, path, "", body}}
    case path <> query <> rest:
      Full{Request{method, path, query, body}}

def Http.request.line(parts: List<&2, String>, body: String) -> Parse:
  match parts:
    case method <> target <> rest:
      Http.request.target(method, String.split(target, '?'), body)
    case _:
      Bad{}

def Http.request(lines: List<&2, String>, body: String) -> Parse:
  match lines:
    case Nil{}:
      Bad{}
    case h <> t:
      Http.request.line(String.split(h, ' '), body)

def Http.parse.cut(cut: Maybe<&2, Cut>) -> Parse:
  match cut:
    case None{}:
      More{}
    case Some{Cut{head, +body}}:
      +lines = Text.lines(String.lines(Http.ascii(head)))
      +want = Http.length(lines)
      Bool.pick(Unit -> Parse, Nat.is_lt(List.length(&2, U32, body), want),
        u => More{},
        u => Http.request(lines,
          Utf8.decode(List.take(&2, U32, body, want))))(Unit{})

# The request that the bytes hold, when all of it is there.
def Http.parse(bytes: List<&2, U32>) -> Parse:
  Http.parse.cut(Http.cut(bytes, 0n, Nil{}))

def Http.param.put(hit: Maybe<&2, String>, rest: String) -> String:
  match hit:
    case None{}:
      rest
    case Some{value}:
      value

def Http.param.in(parts: List<&2, String>, +key: String) -> String:
  match parts:
    case Nil{}:
      ""
    case h <> t:
      Http.param.put(Text.cut(key, h), Http.param.in(t, key))

# The value of a parameter of the query. Empty when it is not there.
def Http.param(query: String, key: String) -> String:
  Http.param.in(String.split(query, '&'), key ++ "=")

# Responses
# ---------

# The connection closes after the response, so the body needs no length.
def Http.response(status: String, kind: String, body: String) -> String:
  "HTTP/1.1 " ++ status ++ "\r\nContent-Type: " ++ kind ++
  "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff" ++
  "\r\nConnection: close\r\n\r\n" ++ body

def Http.html(body: String) -> String:
  Http.response("200 OK", "text/html; charset=utf-8", body)

def Http.text(status: String, body: String) -> String:
  Http.response(status, "text/plain; charset=utf-8", body)
