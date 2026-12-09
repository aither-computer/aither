# The run-time checks of http. Run: bend http/check.bend

import Base
import ./http.bend as H
import ./client.bend as C

type Check is Data:
  Check{name: String, ok: Bool}

def ascii(s: String) -> List<&2, U32>:
  match s:
    case SNil{}:
      Nil{}
    case SCon{c, t}:
      Char.to_u32(c) <> ascii(t)

def req(text: String) -> H.Parse:
  H.Http.parse(ascii(text))

def is_more(p: H.Parse) -> Bool:
  match p:
    case H.More{}:
      True{}
    case _:
      False{}

def is_bad(p: H.Parse) -> Bool:
  match p:
    case H.Bad{}:
      True{}
    case _:
      False{}

def full(p: H.Parse, method: String, path: String, query: String, body: String) -> Bool:
  match p:
    case H.Full{H.Request{m, pa, q, b}}:
      Bool.and(Bool.and(String.eq(m, method), String.eq(pa, path)),
        Bool.and(String.eq(q, query), String.eq(b, body)))
    case _:
      False{}

def reply(r: C.Try(C.Reply), status: String, body: String) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{C.Reply{s, b}}:
      Bool.and(String.eq(s, status), String.eq(b, body))

def checks() -> List<&2, Check>:
  [
    Check{"a GET with a query",
      full(req("GET /run?cell=3&token=ab HTTP/1.1\r\nHost: x\r\n\r\n"), "GET", "/run", "cell=3&token=ab", "")},
    Check{"a POST with a body of its Content-Length",
      full(req("POST /predict HTTP/1.1\r\nContent-Length: 7\r\n\r\n5.1,3.5"), "POST", "/predict", "", "5.1,3.5")},
    Check{"a body that is not complete asks for more bytes",
      is_more(req("POST /p HTTP/1.1\r\nContent-Length: 9\r\n\r\n5.1"))},
    Check{"a head that is not complete asks for more bytes", is_more(req("GET / HTTP/1.1\r\nHost"))},
    Check{"a request line with no target is bad", is_bad(req("GET\r\n\r\n"))},
    Check{"a body is UTF-8", String.eq(H.Utf8.decode([195, 164, 226, 130, 172]), "ä€")},
    Check{"param finds the first value of a key",
      String.eq(H.Http.param("a=1&cell=2&cell=3", "cell"), "2")},
    Check{"param of a missing key is empty", String.is_empty(H.Http.param("a=1", "b"))},
    Check{"a response has its status, type and body",
      String.eq(H.Http.text("404 Not Found", "no"),
        "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\nno")},
    Check{"a client request counts the UTF-8 bytes of its body",
      String.eq(H.Utf8.decode(C.Client.request("POST", "h", "/p", "ä")),
        "POST /p HTTP/1.1\r\nHost: h\r\nContent-Length: 2\r\nConnection: close\r\n\r\nä")},
    Check{"a request that the client writes, the server reads",
      full(H.Http.parse(C.Client.request("POST", "h", "/predict", "5.1,3.5\n")), "POST", "/predict", "", "5.1,3.5\n")},
    Check{"an answer gives its status and its body",
      reply(C.Reply.of(H.Http.text("400 Bad Request", "a\r\n\r\nb")), "400 Bad Request", "a\r\n\r\nb")}
  ]

def line(name: String, ok: Bool) -> String:
  Bool.pick(String, ok, "ok    ", "FAIL  ") ++ name

def report(cs: List<&2, Check>, failed: U32) -> IO(U32):
  match cs:
    case Nil{}:
      IO.pure(U32, failed)
    case Check{name, +ok} <> t:
      IO.bind(Unit, U32, IO.print(line(name, ok)),
        u => report(t, (failed + Bool.to_u32(Bool.not(ok)) : U32)))

def run() -> IO(U32):
  report(checks(), 0)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
