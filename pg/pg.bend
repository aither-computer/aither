# pg: a PostgreSQL client in Bend.
#
#   +cfg = Pg.Config{"127.0.0.1", 5432, "aither", "secret", "aither"}
#   c : Pg.Try(Pg.Conn) <- Pg.connect(cfg)
#   ...  Pg.query(conn, "select 1")  Pg.exec(conn, "insert .. $1", [Some{"x"}])
#
# A connection is one socket. Each call sends its messages and reads the
# answers up to ReadyForQuery, so the connection is ready for the next
# call. The values of the rows are text, as PostgreSQL writes them.

import Base
import ./wire.bend as W
import ./scram.bend as S
import ../crypto/crypto.bend as C
import ../frame/frame.bend as F

# Settings and errors
# -------------------

type Config is Data:
  Config{host: String, port: U32, user: String, password: String, database: String}

# An error of the server, from the fields of its message.
type Problem is Data:
  Problem{severity: String, code: String, message: String, detail: String}

type Error is Data:
  NetError{why: String}
  ProtocolError{why: String}
  AuthError{why: String}
  ServerError{problem: Problem}

def Try(-A: Type) -> Type:
  Result<&2, &1, Error, A>

def Problem.of(+ns: List<&2, W.Note>) -> Problem:
  Problem{W.Note.find(ns, 83), W.Note.find(ns, 67), W.Note.find(ns, 77),
    W.Note.find(ns, 68)}

def Problem.code(p: Problem) -> String:
  match p:
    case Problem{severity, code, message, detail}:
      code

def Problem.show(p: Problem) -> String:
  match p:
    case Problem{severity, code, message, +detail}:
      severity ++ " " ++ code ++ ": " ++ message ++
        Bool.pick(String, String.is_empty(detail), "", " (" ++ detail ++ ")")

def Error.show(e: Error) -> String:
  match e:
    case NetError{why}:
      "network: " ++ why
    case ProtocolError{why}:
      "protocol: " ++ why
    case AuthError{why}:
      "authentication: " ++ why
    case ServerError{p}:
      Problem.show(p)

# Results
# -------

# A column of a result: its name and the oid of its type (23 int4, 25
# text, 701 float8, ...).
type Column is Data:
  Column{name: String, kind: U32}

# The result of one statement: the columns and rows (empty for a command
# with no rows) and the command tag ("SELECT 2", "INSERT 0 1", ...).
type Table is Data:
  Table{columns: List<&2, Column>, rows: List<&2, List<&2, Maybe<&2, String>>>, tag: String}

def Table.columns(t: Table) -> List<&2, Column>:
  match t:
    case Table{columns, rows, tag}:
      columns

def Table.rows(t: Table) -> List<&2, List<&2, Maybe<&2, String>>>:
  match t:
    case Table{columns, rows, tag}:
      rows

def Table.tag(t: Table) -> String:
  match t:
    case Table{columns, rows, tag}:
      tag

# The tables of a call, or its error. It is Data, so it can be used many
# times.
def Rows() -> Data:
  Result<&2, &2, Error, List<&2, Table>>

def Columns.of(fs: List<&2, W.Field>) -> List<&2, Column>:
  match fs:
    case Nil{}:
      Nil{}
    case W.Field{name, table, column, kind, size, modifier, format} <> t:
      Column{name, kind} <> Columns.of(t)

def Values.of(vs: List<&2, Maybe<&2, List<&2, U32>>>) -> List<&2, Maybe<&2, String>>:
  match vs:
    case Nil{}:
      Nil{}
    case None{} <> t:
      None{} <> Values.of(t)
    case Some{b} <> t:
      Some{W.Utf8.decode(b)} <> Values.of(t)

# The answers so far: the tables (last first), the columns and the rows
# (last first) of the statement that runs, and the first error.
type Acc is Data:
  Acc{tables: List<&2, Table>, columns: List<&2, Column>,
    rows: List<&2, List<&2, Maybe<&2, String>>>, problem: Maybe<&2, Problem>}

def Acc.new() -> Acc:
  Acc{Nil{}, Nil{}, Nil{}, None{}}

def Acc.keep(p: Maybe<&2, Problem>, ns: List<&2, W.Note>) -> Maybe<&2, Problem>:
  match p:
    case None{}:
      Some{Problem.of(ns)}
    case Some{q}:
      Some{q}

def Acc.step.of(tables: List<&2, Table>, +columns: List<&2, Column>,
  +rows: List<&2, List<&2, Maybe<&2, String>>>, problem: Maybe<&2, Problem>,
  m: W.Back) -> Acc:
  match m:
    case W.Rows{fs}:
      Acc{tables, Columns.of(fs), Nil{}, problem}
    case W.Row{vs}:
      Acc{tables, columns, Values.of(vs) <> rows, problem}
    case W.Complete{tag}:
      Acc{Table{columns, List.reverse(&2, List<&2, Maybe<&2, String>>, rows), tag} <> tables,
        Nil{}, Nil{}, problem}
    case W.Error{ns}:
      Acc{tables, columns, rows, Acc.keep(problem, ns)}
    case _:
      Acc{tables, columns, rows, problem}

def Acc.step(a: Acc, m: W.Back) -> Acc:
  match a:
    case Acc{tables, +columns, +rows, problem}:
      Acc.step.of(tables, columns, rows, problem, m)

def Acc.answer.of(p: Maybe<&2, Problem>, tables: List<&2, Table>) ->
  Rows():
  match p:
    case Some{q}:
      Fail{ServerError{q}}
    case None{}:
      Done{List.reverse(&2, Table, tables)}

def Acc.answer(a: Acc) -> Rows():
  match a:
    case Acc{tables, columns, rows, problem}:
      Acc.answer.of(problem, tables)

# The connection
# --------------

# The socket and the bytes that came and were not read yet.
type Conn is Type:
  Conn{sock: Socket, buf: List<&2, U32>}

def Got() -> Type:
  Conn & Try(W.Back)

def Net.res.show(e: U32 & String) -> String:
  (code, why) = e
  why

def Conn.next.wrap(r: W.Dec(W.Back)) -> Try(W.Back):
  match r:
    case Fail{why}:
      Fail{ProtocolError{why}}
    case Done{m}:
      Done{m}

def Conn.next.decode(sock: Socket, cut: W.Cut) -> IO(Got()):
  match cut:
    case W.Cut{frame, rest}:
      IO.pure(Got(), (Conn{sock, rest}, Conn.next.wrap(W.Back.read(frame))))

def Conn.next.res(sock: Socket, buf: List<&2, U32>,
  res: Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>,
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  match res:
    case Fail{e}:
      IO.pure(Got(), (Conn{sock, buf}, Fail{NetError{Net.res.show(e)}}))
    case Done{None{}}:
      IO.pure(Got(), (Conn{sock, buf}, Fail{NetError{"the server closed the connection"}}))
    case Done{Some{chunk}}:
      more(sock, List.append(&2, U32, buf, chunk))

def Conn.next.got(buf: List<&2, U32>,
  r: Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>,
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  (sock, res) = r
  Conn.next.res(sock, buf, res, more)

def Conn.next.cut(sock: Socket, +buf: List<&2, U32>, cut: Maybe<&2, W.Cut>,
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  match cut:
    case Some{c}:
      Conn.next.decode(sock, c)
    case None{}:
      IO.bind(Socket & Result<&1, &1, U32 & String, Maybe<&1, List<&2, U32>>>, Got(),
        TCP.recv_bytes(sock, 65536), r => Conn.next.got(buf, r, more))

# The next message from the server. fuel: the count of reads that are
# left for one message.
def Conn.next.go(fuel: Nat, sock: Socket, +buf: List<&2, U32>) -> IO(Got()):
  match fuel:
    case 0n:
      IO.pure(Got(), (Conn{sock, buf}, Fail{NetError{"a message is too large"}}))
    case 1n+p:
      Conn.next.cut(sock, buf, W.Frame.cut(buf), s => b => Conn.next.go(p, s, b))

def Conn.next(c: Conn) -> IO(Got()):
  match c:
    case Conn{sock, buf}:
      Conn.next.go(100000n, sock, buf)

def Conn.sent.of(res: Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>) -> Try(Unit):
  match res:
    case Fail{(e, unsent)}:
      Fail{NetError{Net.res.show(e)}}
    case Done{u}:
      Done{u}

def Conn.sent(r: Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>,
  buf: List<&2, U32>) -> IO(Conn & Try(Unit)):
  (sock, res) = r
  IO.pure(Conn & Try(Unit), (Conn{sock, buf}, Conn.sent.of(res)))

def Fronts.write(ms: List<&2, W.Front>) -> List<&2, U32>:
  match ms:
    case Nil{}:
      Nil{}
    case m <> t:
      List.append(&2, U32, W.Front.write(m), Fronts.write(t))

# Sends the messages.
def Conn.send(c: Conn, ms: List<&2, W.Front>) -> IO(Conn & Try(Unit)):
  match c:
    case Conn{sock, buf}:
      IO.bind(Socket & Result<&1, &1, (U32 & String) & List<&2, U32>, Unit>, Conn & Try(Unit),
        TCP.send_bytes(sock, Fronts.write(ms)), r => Conn.sent(r, buf))

# Answers
# -------

def Answer() -> Type:
  Conn & Rows()

def Collect.step.of(conn: Conn, acc: Acc, r: Try(W.Back),
  more: Conn -> Acc -> IO(Answer())) -> IO(Answer()):
  match r:
    case Fail{e}:
      IO.pure(Answer(), (conn, Fail{e}))
    case Done{W.Idle{s}}:
      IO.pure(Answer(), (conn, Acc.answer(acc)))
    case Done{m}:
      more(conn, Acc.step(acc, m))

def Collect.step(acc: Acc, got: Got(), more: Conn -> Acc -> IO(Answer())) ->
  IO(Answer()):
  (conn, r) = got
  Collect.step.of(conn, acc, r, more)

# Reads the answers up to ReadyForQuery. fuel: the count of messages.
def Collect.go(fuel: Nat, conn: Conn, acc: Acc) -> IO(Answer()):
  match fuel:
    case 0n:
      IO.pure(Answer(), (conn, Fail{ProtocolError{"too many messages"}}))
    case 1n+p:
      IO.bind(Got(), Answer(), Conn.next(conn),
        got => Collect.step(acc, got, c => a => Collect.go(p, c, a)))

def Collect.sent.of(conn: Conn, res: Try(Unit)) -> IO(Answer()):
  match res:
    case Fail{e}:
      IO.pure(Answer(), (conn, Fail{e}))
    case Done{u}:
      Collect.go(4294967295n, conn, Acc.new())

def Collect.sent(r: Conn & Try(Unit)) -> IO(Answer()):
  (conn, res) = r
  Collect.sent.of(conn, res)

# Runs the SQL text with the simple protocol. The text can hold many
# statements; each one gives a table. On an error the server stops at
# that statement and rolls back its implicit transaction.
def Pg.query(conn: Conn, sql: String) -> IO(Answer()):
  IO.bind(Conn & Try(Unit), Answer(), Conn.send(conn, [W.Query{sql}]), Collect.sent)

def Params.of(vs: List<&2, Maybe<&2, String>>) -> List<&2, Maybe<&2, List<&2, U32>>>:
  match vs:
    case Nil{}:
      Nil{}
    case None{} <> t:
      None{} <> Params.of(t)
    case Some{s} <> t:
      Some{W.Utf8.encode(s)} <> Params.of(t)

# Runs one statement with parameters $1, $2, ... (the extended protocol).
# The values go as text, apart from the SQL, so a value can never change
# the statement. None is NULL.
def Pg.exec(conn: Conn, sql: String, params: List<&2, Maybe<&2, String>>) ->
  IO(Answer()):
  IO.bind(Conn & Try(Unit), Answer(),
    Conn.send(conn, [W.Parse{"", sql, Nil{}}, W.Bind{"", "", Params.of(params)},
      W.Describe{80, ""}, W.Execute{"", 0}, W.Sync{}]),
    Collect.sent)

def Pg.close.sock(r: Conn & Try(Unit)) -> IO(Unit):
  (conn, res) = r
  match conn:
    case Conn{sock, buf}:
      Socket.close(sock)

# Closes the connection.
def Pg.close(conn: Conn) -> IO(Unit):
  IO.bind(Conn & Try(Unit), Unit, Conn.send(conn, [W.Terminate{}]),
    r => Pg.close.sock(r))

# Startup and authentication
# --------------------------

# Where SCRAM is: not started, or the client sent its first message (its
# nonce), or the client sent its final message (the signature to check).
type Sasl is Data:
  NoSasl{}
  SentFirst{nonce: String}
  SentFinal{f: S.Final}

def Login() -> Type:
  Conn & Try(Unit)

def Login.fail(conn: Conn, e: Error) -> IO(Login()):
  IO.pure(Login(), (conn, Fail{e}))

def Login.sent.of(conn: Conn, res: Try(Unit), sasl: Sasl,
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match res:
    case Fail{e}:
      Login.fail(conn, e)
    case Done{u}:
      more(conn, sasl)

def Login.sent(r: Conn & Try(Unit), sasl: Sasl, more: Conn -> Sasl -> IO(Login())) ->
  IO(Login()):
  (conn, res) = r
  Login.sent.of(conn, res, sasl, more)

# Sends a SASL message ('p'): the first one names the mechanism.
def Sasl.initial(msg: String) -> W.Front:
  +data = W.Utf8.encode(msg)
  W.Password{List.append(&2, U32, W.W.cstr("SCRAM-SHA-256"),
    List.append(&2, U32, W.W.i32(U32.from_nat(List.length(&2, U32, data))), data))}

def Login.final(conn: Conn, +cfg: Config, +nonce: String, r: W.Dec(S.Final),
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match r:
    case Fail{why}:
      Login.fail(conn, AuthError{why})
    case Done{+f}:
      IO.bind(Conn & Try(Unit), Login(),
        Conn.send(conn, [W.Password{W.Utf8.encode(S.Final.message(f))}]),
        s => Login.sent(s, SentFinal{f}, more))

def Nonce.bytes(ws: List<&2, U32>) -> List<&2, U32>:
  match ws:
    case Nil{}:
      Nil{}
    case w <> t:
      List.append(&2, U32, C.Bytes.be32(w), Nonce.bytes(t))

def Login.nonce(conn: Conn, +cfg: Config, words: List<&2, U32>,
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  +nonce = C.Base64.encode(Nonce.bytes(words))
  IO.bind(Conn & Try(Unit), Login(),
    Conn.send(conn, [Sasl.initial(S.Scram.first("", nonce))]),
    s => Login.sent(s, SentFirst{nonce}, more))

def Nonce.word(r: Result<&1, &1, U32 & String, U32>) -> U32:
  match r:
    case Fail{e}:
      0
    case Done{n}:
      n

# Six random words: 24 bytes for the nonce of the client.
def Nonce.words(n: Nat) -> IO(List<&2, U32>):
  match n:
    case 0n:
      IO.pure(List<&2, U32>, Nil{})
    case 1n+p:
      do IO<List<&2, U32>>:
        r : Result<&1, &1, U32 & String, U32> <- IO.random_u32()
        t : List<&2, U32> <- Nonce.words(p)
        return Nonce.word(r) <> t

def Login.config.password(c: Config) -> String:
  match c:
    case Config{host, port, user, password, database}:
      password

def Login.check(conn: Conn, ok: Bool, more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match ok:
    case True{}:
      more(conn, NoSasl{})
    case False{}:
      Login.fail(conn, AuthError{"the server did not prove that it knows the password"})

def Login.server_first(conn: Conn, +cfg: Config, sasl: Sasl, server: String,
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match sasl:
    case SentFirst{+nonce}:
      Login.final(conn, cfg, nonce,
        S.Scram.final(Login.config.password(cfg), "", nonce, server), more)
    case _:
      Login.fail(conn, AuthError{"a SCRAM message came out of order"})

def Login.server_final(conn: Conn, sasl: Sasl, server: String,
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match sasl:
    case SentFinal{f}:
      Login.check(conn, S.Scram.verify(f, server), more)
    case _:
      Login.fail(conn, AuthError{"a SCRAM message came out of order"})

# The kinds of authentication requests.
type Ask is Data:
  AskOk{}
  AskClear{}
  AskSasl{}
  AskContinue{}
  AskFinal{}
  AskOther{code: U32}

def Ask.of(+code: U32) -> Ask:
  Bool.pick(Ask, U32.is_eq(code, 0), AskOk{},
  Bool.pick(Ask, U32.is_eq(code, 3), AskClear{},
  Bool.pick(Ask, U32.is_eq(code, 10), AskSasl{},
  Bool.pick(Ask, U32.is_eq(code, 11), AskContinue{},
  Bool.pick(Ask, U32.is_eq(code, 12), AskFinal{}, AskOther{code})))))

def Login.sasl(conn: Conn, +cfg: Config, scram: Bool,
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match scram:
    case True{}:
      IO.bind(List<&2, U32>, Login(), Nonce.words(6n),
        ws => Login.nonce(conn, cfg, ws, more))
    case False{}:
      Login.fail(conn, AuthError{"the server offers no SCRAM-SHA-256"})

# One authentication request of the server.
def Login.auth(conn: Conn, +cfg: Config, sasl: Sasl, ask: Ask, data: List<&2, U32>,
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match ask:
    case AskOk{}:
      more(conn, sasl)
    case AskClear{}:
      IO.bind(Conn & Try(Unit), Login(),
        Conn.send(conn, [W.Password{W.W.cstr(Login.config.password(cfg))}]),
        s => Login.sent(s, sasl, more))
    case AskSasl{}:
      Login.sasl(conn, cfg, String.contains(W.Utf8.decode(data), "SCRAM-SHA-256"), more)
    case AskContinue{}:
      Login.server_first(conn, cfg, sasl, W.Utf8.decode(data), more)
    case AskFinal{}:
      Login.server_final(conn, sasl, W.Utf8.decode(data), more)
    case AskOther{code}:
      Login.fail(conn, AuthError{"the server asks for an authentication that pg does not know (code " ++
        U32.show(code) ++ "); use scram-sha-256, password or trust"})

def Login.step.of(conn: Conn, +cfg: Config, sasl: Sasl, r: Try(W.Back),
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  match r:
    case Fail{e}:
      Login.fail(conn, e)
    case Done{W.Auth{code, data}}:
      Login.auth(conn, cfg, sasl, Ask.of(code), data, more)
    case Done{W.Error{ns}}:
      Login.fail(conn, ServerError{Problem.of(ns)})
    case Done{W.Idle{s}}:
      IO.pure(Login(), (conn, Done{Unit{}}))
    case Done{m}:
      more(conn, sasl)

def Login.step(+cfg: Config, sasl: Sasl, got: Got(),
  more: Conn -> Sasl -> IO(Login())) -> IO(Login()):
  (conn, r) = got
  Login.step.of(conn, cfg, sasl, r, more)

# Reads the messages of the startup up to ReadyForQuery.
def Login.go(fuel: Nat, conn: Conn, +cfg: Config, sasl: Sasl) -> IO(Login()):
  match fuel:
    case 0n:
      Login.fail(conn, ProtocolError{"the startup does not end"})
    case 1n+p:
      IO.bind(Got(), Login(), Conn.next(conn),
        got => Login.step(cfg, sasl, got, c => s => Login.go(p, c, cfg, s)))

def Startup.of(c: Config) -> W.Front:
  match c:
    case Config{host, port, user, password, database}:
      W.Startup{[W.Setting{"user", user}, W.Setting{"database", database},
        W.Setting{"client_encoding", "UTF8"}, W.Setting{"application_name", "aither"}]}

def Connect.login.of(conn: Conn, res: Try(Unit)) -> IO(Try(Conn)):
  match res:
    case Fail{e}:
      IO.bind(Unit, Try(Conn), Pg.close(conn), u => IO.pure(Try(Conn), Fail{e}))
    case Done{u}:
      IO.pure(Try(Conn), Done{conn})

def Connect.login(r: Login()) -> IO(Try(Conn)):
  (conn, res) = r
  Connect.login.of(conn, res)

def Connect.started.of(conn: Conn, +cfg: Config, res: Try(Unit)) -> IO(Try(Conn)):
  match res:
    case Fail{e}:
      Connect.login.of(conn, Fail{e})
    case Done{u}:
      IO.bind(Login(), Try(Conn), Login.go(1000n, conn, cfg, NoSasl{}), Connect.login)

def Connect.started(+cfg: Config, r: Conn & Try(Unit)) -> IO(Try(Conn)):
  (conn, res) = r
  Connect.started.of(conn, cfg, res)

def Connect.sock(+cfg: Config, r: Result<&1, &1, U32 & String, Socket>) -> IO(Try(Conn)):
  match r:
    case Fail{e}:
      IO.pure(Try(Conn), Fail{NetError{Net.res.show(e)}})
    case Done{sock}:
      IO.bind(Conn & Try(Unit), Try(Conn),
        Conn.send(Conn{sock, Nil{}}, [Startup.of(cfg)]), r => Connect.started(cfg, r))

def Config.host(c: Config) -> String:
  match c:
    case Config{host, port, user, password, database}:
      host

def Config.port(c: Config) -> U32:
  match c:
    case Config{host, port, user, password, database}:
      port

# Opens a connection and logs in: trust, a password in clear, or
# SCRAM-SHA-256. TLS is not there yet: use pg on a network that you trust
# (the tailnet), or on 127.0.0.1.
def Pg.connect(+cfg: Config) -> IO(Try(Conn)):
  IO.bind(Result<&1, &1, U32 & String, Socket>, Try(Conn),
    TCP.connect(Config.host(cfg), Config.port(cfg)), r => Connect.sock(cfg, r))

# Takes apart the answer of a call: the connection and the result. For a
# chain of calls:
#   IO.bind(Answer(), X, Pg.query(conn, "..."), r => Pg.with(Try(..), X, r, c => res => ..))
def Pg.with(-A: Type, -B: Type, r: Conn & A, f: Conn -> A -> IO(B)) -> IO(B):
  (conn, x) = r
  f(conn, x)

def Frame.names(cs: List<&2, Column>) -> List<&2, String>:
  match cs:
    case Nil{}:
      Nil{}
    case Column{name, kind} <> t:
      name <> Frame.names(t)

def Frame.row(vs: List<&2, Maybe<&2, String>>) -> List<&2, String>:
  match vs:
    case Nil{}:
      Nil{}
    case v <> t:
      Maybe.default(&2, String, v, "") <> Frame.row(t)

def Frame.rows(rs: List<&2, List<&2, Maybe<&2, String>>>) -> List<&2, List<&2, String>>:
  match rs:
    case Nil{}:
      Nil{}
    case r <> t:
      Frame.row(r) <> Frame.rows(t)

# The frame of a table, for the frame package: a column of numbers when
# each value is a number, else a column of text. NULL becomes the empty
# text (a frame has no NULL yet).
def Pg.frame(t: Table) -> F.Frame:
  match t:
    case Table{columns, rows, tag}:
      F.Frame.build(Frame.names(columns), Frame.rows(rows))
