# The run-time checks of pg. Run: bend pg/check.bend
#
# The codec and SCRAM checks need nothing. The live checks need a
# PostgreSQL on 127.0.0.1 at the port in AITHER_PG_PORT, with the users of
# pg/README.md (trust, password and scram-sha-256). With no
# AITHER_PG_PORT, they are skipped.

import Base
import ../crypto/crypto.bend as C
import ./wire.bend as W
import ./scram.bend as S
import ./pg.bend as P
import ../frame/frame.bend as F

type Check is Data:
  Check{name: String, ok: Bool}

def U32s.eq(a: List<&2, U32>, b: List<&2, U32>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(U32.is_eq(x, y), U32s.eq(xt, yt))
    case _ _:
      False{}

# The codec
# ---------

def again.read(r: W.Dec(W.Back)) -> List<&2, U32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{m}:
      W.Back.write(m)

def again.of(c: Maybe<&2, W.Cut>) -> List<&2, U32>:
  match c:
    case None{}:
      Nil{}
    case Some{W.Cut{f, rest}}:
      again.read(W.Back.read(f))

# A message from the server that is written, cut and read gives the same
# bytes.
def back(+m: W.Back) -> Bool:
  U32s.eq(again.of(W.Frame.cut(W.Back.write(m))), W.Back.write(m))

def samples() -> List<&2, W.Back>:
  [
    W.Auth{10, C.Bytes.ascii("SCRAM-SHA-256")},
    W.Status{"server_version", "17.2"},
    W.BackendKey{4242, 4294967295},
    W.Idle{73},
    W.Rows{[W.Field{"id", 16384, 1, 23, 4, 4294967295, 0}, W.Field{"näme", 0, 0, 25, 65535, 4294967295, 0}]},
    W.Row{[Some{C.Bytes.ascii("1")}, None{}, Some{Nil{}}]},
    W.Complete{"SELECT 2"},
    W.Error{[W.Note{83, "ERROR"}, W.Note{67, "22012"}, W.Note{77, "division by zero"}]},
    W.Notice{Nil{}},
    W.EmptyQuery{}, W.Parsed{}, W.Bound{}, W.Closed{}, W.NoData{}, W.Suspended{},
    W.Params{[23, 25]},
    W.Notify{7, "jobs", "ready"},
    W.Other{86, [1, 2, 3]}
  ]

def backs(ms: List<&2, W.Back>) -> Bool:
  match ms:
    case Nil{}:
      True{}
    case m <> t:
      Bool.and(back(m), backs(t))

def front.read(r: W.Dec(W.Front)) -> List<&2, U32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{m}:
      W.Front.write(m)

def front.of(c: Maybe<&2, W.Cut>) -> List<&2, U32>:
  match c:
    case None{}:
      Nil{}
    case Some{W.Cut{f, rest}}:
      front.read(W.Front.read(f))

# A message from a client that is written, cut and read gives the same
# bytes. The startup has no tag.
def front(+m: W.Front, untagged: Bool) -> Bool:
  U32s.eq(front.of(Bool.pick(Maybe<&2, W.Cut>, untagged,
    W.Frame.cut.untagged(W.Front.write(m)), W.Frame.cut(W.Front.write(m)))), W.Front.write(m))

def fronts() -> Bool:
  Bool.and(front(W.Startup{[W.Setting{"user", "ä"}, W.Setting{"database", "x"}]}, True{}),
  Bool.and(front(W.Password{[1, 2, 0, 3]}, False{}),
  Bool.and(front(W.Query{"select 'a'; select 2"}, False{}),
  Bool.and(front(W.Parse{"s1", "select $1::int", [23]}, False{}),
  Bool.and(front(W.Bind{"", "s1", [Some{[49]}, None{}, Some{Nil{}}]}, False{}),
  Bool.and(front(W.Describe{80, ""}, False{}),
  Bool.and(front(W.Execute{"", 0}, False{}),
  Bool.and(front(W.Release{83, "s1"}, False{}),
  Bool.and(front(W.Sync{}, False{}), Bool.and(front(W.Flush{}, False{}), front(W.Terminate{}, False{})))))))))))

def frames.rest(c: Maybe<&2, W.Cut>) -> Bool:
  match c:
    case None{}:
      False{}
    case Some{W.Cut{f, rest}}:
      U32s.eq(rest, W.Back.write(W.Complete{"x"}))

def frames.short(c: Maybe<&2, W.Cut>) -> Bool:
  match c:
    case None{}:
      True{}
    case Some{x}:
      False{}

# Two frames in one buffer, and a frame that is not complete.
def frames() -> Bool:
  +two = List.append(&2, U32, W.Back.write(W.Idle{73}), W.Back.write(W.Complete{"x"}))
  Bool.and(frames.rest(W.Frame.cut(two)),
    frames.short(W.Frame.cut(List.take(&2, U32, W.Back.write(W.Complete{"abc"}), 6n))))

def scram.message(r: W.Dec(S.Final)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ e
    case Done{f}:
      S.Final.message(f)

def scram.verify(r: W.Dec(S.Final), server: String) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{f}:
      S.Scram.verify(f, server)

def rfc() -> W.Dec(S.Final):
  S.Scram.final("pencil", "user", "rOprNGfwEbeRWgbNEkqO",
    "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096")

def checks() -> List<&2, Check>:
  [
    Check{"a query message has its bytes", U32s.eq(W.Front.write(W.Query{"select 1"}),
      [81, 0, 0, 0, 13, 115, 101, 108, 101, 99, 116, 32, 49, 0])},
    Check{"the startup message asks for protocol 3.0",
      U32s.eq(List.take(&2, U32, W.Front.write(W.Startup{Nil{}}), 9n), [0, 0, 0, 9, 0, 3, 0, 0, 0])},
    Check{"each message from the server is read back as it was written", backs(samples())},
    Check{"each message from a client is read back as it was written", fronts()},
    Check{"a buffer gives its first frame and keeps the rest; a short one gives none", frames()},
    Check{"text goes to UTF-8 and back",
      String.eq(W.Utf8.decode(W.Utf8.encode("añ€𝄞 ok")), "añ€𝄞 ok")},
    Check{"SCRAM gives the final message of RFC 7677: " ++ scram.message(rfc()),
      String.eq(scram.message(rfc()),
        "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ=")},
    Check{"SCRAM accepts the signature of the server of RFC 7677",
      scram.verify(rfc(), "v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=")},
    Check{"SCRAM refuses an other signature", Bool.not(scram.verify(rfc(), "v=AAAA"))},
    Check{"SCRAM refuses a server nonce that does not start with the nonce of the client",
      String.starts_with(scram.message(S.Scram.final("pencil", "user", "abc", "r=xyz,s=QUJD,i=1")), "error")}
  ]

# Live checks
# -----------

def cfg(+port: U32, user: String, password: String) -> P.Config:
  P.Config{"127.0.0.1", port, user, password, "aither"}

def cell.of(m: Maybe<&2, Maybe<&2, String>>) -> Maybe<&2, String>:
  match m:
    case None{}:
      None{}
    case Some{v}:
      v

def cell.row(r: Maybe<&2, List<&2, Maybe<&2, String>>>, +col: Nat) -> Maybe<&2, String>:
  match r:
    case None{}:
      None{}
    case Some{vs}:
      cell.of(List.get(&2, Maybe<&2, String>, vs, col))

def cell(+t: P.Table, +row: Nat, +col: Nat) -> Maybe<&2, String>:
  cell.row(List.get(&2, List<&2, Maybe<&2, String>>, P.Table.rows(t), row), col)

def has(m: Maybe<&2, String>, want: String) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{s}:
      String.eq(s, want)

def is_null(m: Maybe<&2, String>) -> Bool:
  match m:
    case None{}:
      True{}
    case Some{s}:
      False{}

def last(+ts: List<&2, P.Table>) -> P.Table:
  Maybe.default(&2, P.Table, List.last(&2, P.Table, ts), P.Table{Nil{}, Nil{}, ""})

def tables(r: P.Rows()) -> List<&2, P.Table>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{ts}:
      ts

def shown(r: P.Rows()) -> String:
  match r:
    case Fail{e}:
      P.Error.show(e)
    case Done{ts}:
      "ok"

def code(r: P.Rows()) -> String:
  match r:
    case Fail{P.ServerError{p}}:
      P.Problem.code(p)
    case _:
      ""

def conn.err(r: P.Try(P.Conn)) -> String:
  match r:
    case Fail{e}:
      P.Error.show(e)
    case Done{c}:
      "connected"

def conn.code(r: P.Try(P.Conn)) -> String:
  match r:
    case Fail{P.ServerError{p}}:
      P.Problem.code(p)
    case Fail{e}:
      P.Error.show(e)
    case Done{c}:
      "connected"

def Answer() -> Type:
  P.Conn & P.Rows()

def Res() -> Data:
  P.Rows()

def setup() -> String:
  "drop table if exists pg_check; create table pg_check (id int primary key, name text, score float8)"

def odd() -> String:
  "x'); drop table pg_check; --"

def text() -> String:
  "ünïcode, \"quoted\", 'single'"

# The checks on a connection with SCRAM. Each step gets the result of the
# step before.
def session.select(conn: P.Conn, +made: Res(), +ins: Res()) -> IO(List<&2, Check>):
  IO.bind(Answer(), List<&2, Check>, P.Pg.query(conn, "select id, name, score from pg_check order by id"),
    r => P.Pg.with(Res(), List<&2, Check>, r, c => +sel =>
      IO.bind(Answer(), List<&2, Check>, P.Pg.query(c, "select 1/0"),
        r2 => P.Pg.with(Res(), List<&2, Check>, r2, c2 => +bad =>
          IO.bind(Answer(), List<&2, Check>, P.Pg.query(c2, "select 'still here'"),
            r3 => P.Pg.with(Res(), List<&2, Check>, r3, c3 => +after =>
              IO.bind(Unit, List<&2, Check>, P.Pg.close(c3), u => IO.pure(List<&2, Check>, [
                Check{"scram: a script of two statements gives two tables: " ++ shown(made),
                  Nat.is_eq(List.length(&2, P.Table, tables(made)), 2n)},
                Check{"scram: three inserts with parameters: " ++ shown(ins),
                  String.eq(P.Table.tag(last(tables(ins))), "INSERT 0 1")},
                Check{"scram: the rows come back in order: " ++ shown(sel),
                  Bool.and(String.eq(P.Table.tag(last(tables(sel))), "SELECT 3"),
                    has(cell(last(tables(sel)), 0n, 2n), "2.5"))},
                Check{"scram: a parameter keeps its text: quotes and UTF-8",
                  has(cell(last(tables(sel)), 0n, 1n), text())},
                Check{"scram: None is NULL", is_null(cell(last(tables(sel)), 1n, 1n))},
                Check{"scram: a parameter cannot change the statement",
                  has(cell(last(tables(sel)), 2n, 1n), odd())},
                Check{"scram: an error has its SQLSTATE: " ++ shown(bad), String.eq(code(bad), "22012")},
                Check{"scram: the connection works after an error",
                  has(cell(last(tables(after)), 0n, 0n), "still here")},
                Check{"scram: a table becomes a frame with its columns and rows",
                  Bool.and(Nat.is_eq(F.Frame.count(P.Pg.frame(last(tables(sel)))), 3n),
                    Nat.is_eq(F.Frame.width(P.Pg.frame(last(tables(sel)))), 3n))}
              ]))))))))

def session.insert(conn: P.Conn, +made: Res()) -> IO(List<&2, Check>):
  IO.bind(Answer(), List<&2, Check>,
    P.Pg.exec(conn, "insert into pg_check values ($1, $2, $3)", [Some{"1"}, Some{text()}, Some{"2.5"}]),
    r => P.Pg.with(Res(), List<&2, Check>, r, c => a =>
      IO.bind(Answer(), List<&2, Check>,
        P.Pg.exec(c, "insert into pg_check values ($1, $2, $3)", [Some{"2"}, None{}, Some{"1"}]),
        r2 => P.Pg.with(Res(), List<&2, Check>, r2, c2 => b =>
          IO.bind(Answer(), List<&2, Check>,
            P.Pg.exec(c2, "insert into pg_check values ($1, $2, $3)", [Some{"3"}, Some{odd()}, None{}]),
            r3 => P.Pg.with(Res(), List<&2, Check>, r3, c3 => ins =>
              session.select(c3, made, ins)))))))

def session(r: P.Try(P.Conn)) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, Check>, [Check{"scram: connect: " ++ P.Error.show(e), False{}}])
    case Done{conn}:
      IO.bind(Answer(), List<&2, Check>, P.Pg.query(conn, setup()),
        r2 => P.Pg.with(Res(), List<&2, Check>, r2, c => made => session.insert(c, made)))

def user.of(r: P.Try(P.Conn), +name: String) -> IO(Check):
  match r:
    case Fail{e}:
      IO.pure(Check, Check{name ++ ": " ++ P.Error.show(e), False{}})
    case Done{conn}:
      IO.bind(Answer(), Check, P.Pg.query(conn, "select current_user"),
        r2 => P.Pg.with(Res(), Check, r2, c => +res =>
          IO.bind(Unit, Check, P.Pg.close(c),
            u => IO.pure(Check, Check{name ++ ": " ++ shown(res),
              Bool.not(String.is_empty(P.Table.tag(last(tables(res)))))}))))

def wrong.of(+code: String) -> IO(Check):
  IO.pure(Check, Check{"a wrong password is refused: " ++ code, String.eq(code, "28P01")})

def wrong(r: P.Try(P.Conn)) -> IO(Check):
  wrong.of(conn.code(r))

def wrong.close(r: P.Try(P.Conn)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.pure(Unit, Unit{})
    case Done{c}:
      P.Pg.close(c)

def live(+port: U32) -> IO(List<&2, Check>):
  do IO<List<&2, Check>>:
    s : P.Try(P.Conn) <- P.Pg.connect(cfg(port, "aither", "secret"))
    cs : List<&2, Check> <- session(s)
    t : P.Try(P.Conn) <- P.Pg.connect(cfg(port, "trusty", ""))
    tc : Check <- user.of(t, "trust: log in and query")
    p : P.Try(P.Conn) <- P.Pg.connect(cfg(port, "clear", "plain"))
    pc : Check <- user.of(p, "password in clear: log in and query")
    w : P.Try(P.Conn) <- P.Pg.connect(cfg(port, "aither", "wrong"))
    wc : Check <- wrong(w)
    return List.append(&2, Check, cs, [tc, pc, wc])

def live.port(r: Result<&1, &1, U32 & String, String>) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.bind(Unit, List<&2, Check>,
        IO.print("skip  live checks: set AITHER_PG_PORT to the port of a test PostgreSQL (pg/README.md)"),
        u => IO.pure(List<&2, Check>, Nil{}))
    case Done{s}:
      live(Maybe.default(&2, U32, U32.read(s), 5432))

def line(name: String, ok: Bool) -> String:
  Bool.pick(String, ok, "ok    ", "FAIL  ") ++ name

# Prints each check. Gives the count of checks that failed.
def report(cs: List<&2, Check>, failed: U32) -> IO(U32):
  match cs:
    case Nil{}:
      IO.pure(U32, failed)
    case Check{name, +ok} <> t:
      IO.bind(Unit, U32, IO.print(line(name, ok)),
        u => report(t, (failed + Bool.to_u32(Bool.not(ok)) : U32)))

def run() -> IO(U32):
  do IO<U32>:
    port : Result<&1, &1, U32 & String, String> <- IO.get_env("AITHER_PG_PORT")
    cs : List<&2, Check> <- live.port(port)
    report(List.append(&2, Check, checks(), cs), 0)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
