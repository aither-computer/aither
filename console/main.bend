# The console server: the dashboard of an aither cluster.
#
#   bend console/main.bend -o aither-console
#   ./aither-console --facts /etc/aither/console.csv --port 8100 --token <t>
#   ./aither-console --facts /etc/aither/console.csv --port 8100 --open
#
# It listens on 127.0.0.1. A proxy in front of it sends / to the console
# and /notebook/ to the notebook server (the image of computers does
# this). With --token, the full page needs the token. With --open, the
# proxy checks the users, and the page is full for each request.

import Base
import ../notebook/http.bend as H
import ./console.bend as K

def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

def Got() -> Type:
  Socket & Maybe<&2, H.Request>

type Config is Data:
  Config{facts: String, token: String, port: U32, open: Bool}

def Config.facts(cfg: Config) -> String:
  match cfg:
    case Config{facts, token, port, open}:
      facts

def Config.token(cfg: Config) -> String:
  match cfg:
    case Config{facts, token, port, open}:
      token

def Config.port(cfg: Config) -> U32:
  match cfg:
    case Config{facts, token, port, open}:
      port

def Config.open(cfg: Config) -> Bool:
  match cfg:
    case Config{facts, token, port, open}:
      open

# The command line
# ----------------

def Args.data(xs: List<String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> Args.data(t)

def Args.flag.put(prev: Bool, h: String, rest: Maybe<&2, String>) ->
  Maybe<&2, String>:
  match prev:
    case False{}:
      rest
    case True{}:
      Some{h}

# The argument after the flag. prev: the argument before was the flag.
def Args.flag(args: List<&2, String>, +flag: String, prev: Bool) ->
  Maybe<&2, String>:
  match args:
    case Nil{}:
      None{}
    case +h <> t:
      Args.flag.put(prev, h, Args.flag(t, flag, String.eq(h, flag)))

def Args.has(args: List<&2, String>, +flag: String) -> Bool:
  match args:
    case Nil{}:
      False{}
    case h <> t:
      Bool.or(String.eq(h, flag), Args.has(t, flag))

def Config.new(+args: List<&2, String>, token: String) -> Config:
  Config{
    Maybe.default(&2, String, Args.flag(args, "--facts", False{}), "/etc/aither/console.csv"),
    Maybe.default(&2, String, Args.flag(args, "--token", False{}), token),
    Maybe.default(&2, U32, U32.read(Maybe.default(&2, String,
      Args.flag(args, "--port", False{}), "8100")), 8100),
    Args.has(args, "--open")}

# Files
# -----

def Fs.read.pick(res: Res(String)) -> String:
  match res:
    case Fail{e}:
      ""
    case Done{text}:
      text

def Fs.read.text(r: File & Res(String)) -> IO(String):
  (file, res) = r
  IO.bind(Unit, String, File.close(file),
    u => IO.pure(String, Fs.read.pick(res)))

def Fs.read.open(res: Res(File)) -> IO(String):
  match res:
    case Fail{e}:
      IO.pure(String, "")
    case Done{file}:
      IO.bind(File & Res(String), String, File.read(file, 1048576), Fs.read.text)

# The text of a file. Empty when the file cannot be read.
def Fs.read(path: String) -> IO(String):
  IO.bind(Res(File), String, File.open(path, "r"), Fs.read.open)

# Requests
# --------

# The dashboard. With no token, or a wrong one, it is a read-only page:
# no links and no tailnet addresses. With --open, it is always full, and
# the links carry no token.
def Serve.home(+cfg: Config, open: Bool) -> IO(String):
  IO.bind(String, String, Fs.read(Config.facts(cfg)),
    text => IO.pure(String,
      H.Http.html(K.Page.html(Bool.pick(String, Config.open(cfg), "", Config.token(cfg)),
        open, K.Facts.read(text)))))

def Serve.path(+cfg: Config, +path: String, query: String) -> IO(String):
  Bool.pick(Unit -> IO(String), String.eq(path, "/health"),
    u => IO.pure(String, H.Http.text("200 OK", "ok")),
    u => Bool.pick(Unit -> IO(String), String.eq(path, "/"),
      v => Serve.home(cfg, Bool.or(Config.open(cfg),
        String.eq(H.Http.param(query, "token"), Config.token(cfg)))),
      v => IO.pure(String, H.Http.text("404 Not Found", "not found")))(Unit{}))(Unit{})

def Serve.request(+cfg: Config, req: H.Request) -> IO(String):
  match req:
    case H.Request{method, path, query, body}:
      Serve.path(cfg, path, query)

# Sockets
# -------

def Server.read.step(all: List<&2, U32>, sock: Socket, parse: H.Parse,
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  match parse:
    case H.More{}:
      more(sock, all)
    case H.Bad{}:
      IO.pure(Got(), (sock, None{}))
    case H.Full{req}:
      IO.pure(Got(), (sock, Some{req}))

def Server.read.res(acc: List<&2, U32>, sock: Socket,
  res: Res(Maybe<&1, List<&2, U32>>),
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  match res:
    case Fail{e}:
      IO.pure(Got(), (sock, None{}))
    case Done{None{}}:
      IO.pure(Got(), (sock, None{}))
    case Done{Some{chunk}}:
      +all = List.append(&2, U32, acc, chunk)
      Server.read.step(all, sock, H.Http.parse(all), more)

def Server.read.got(acc: List<&2, U32>,
  r: Socket & Res(Maybe<&1, List<&2, U32>>),
  more: Socket -> List<&2, U32> -> IO(Got())) -> IO(Got()):
  (sock, res) = r
  Server.read.res(acc, sock, res, more)

# Reads the socket until a request is complete. fuel: the count of reads
# that are left; it sets the limit of the size of a request.
def Server.read(fuel: Nat, sock: Socket, acc: List<&2, U32>) -> IO(Got()):
  match fuel:
    case 0n:
      IO.pure(Got(), (sock, None{}))
    case 1n+p:
      IO.bind(Socket & Res(Maybe<&1, List<&2, U32>>), Got(),
        TCP.recv_bytes(sock, 65536),
        r => Server.read.got(acc, r, s => all => Server.read(p, s, all)))

def Server.send.done(
  r: Socket & Result<&1, &1, (U32 & String) & String, Unit>) -> IO(Unit):
  (sock, res) = r
  Socket.close(sock)

def Server.send(sock: Socket, text: String) -> IO(Unit):
  IO.bind(Socket & Result<&1, &1, (U32 & String) & String, Unit>, Unit,
    TCP.send(sock, text), Server.send.done)

def Server.reply(+cfg: Config, sock: Socket, req: Maybe<&2, H.Request>) ->
  IO(Unit):
  match req:
    case None{}:
      Socket.close(sock)
    case Some{req}:
      IO.bind(String, Unit, Serve.request(cfg, req), Server.send(sock))

def Server.answer(cfg: Config, got: Got()) -> IO(Unit):
  (sock, req) = got
  Server.reply(cfg, sock, req)

# One connection: one request, one response.
def Server.serve(cfg: Config, sock: Socket) -> IO(Unit):
  IO.bind(Got(), Unit, Server.read(16n, sock, Nil{}), Server.answer(cfg))

def Server.accept.res(cfg: Config, listener: Listener, res: Res(Socket),
  next: Listener -> IO(Unit)) -> IO(Unit):
  match res:
    case Fail{e}:
      next(listener)
    case Done{sock}:
      IO.bind(Unit, Unit, IO.spawn(Unit, Server.serve(cfg, sock)),
        u => next(listener))

def Server.accept(cfg: Config, r: Listener & Res(Socket),
  next: Listener -> IO(Unit)) -> IO(Unit):
  (listener, res) = r
  Server.accept.res(cfg, listener, res, next)

# fuel: the count of connections that the server takes.
def Server.loop(fuel: Nat, listener: Listener, +cfg: Config) -> IO(Unit):
  match fuel:
    case 0n:
      Listener.close(listener)
    case 1n+p:
      IO.bind(Listener & Res(Socket), Unit, TCP.accept(listener),
        r => Server.accept(cfg, r, l => Server.loop(p, l, cfg)))

def Main.start(+cfg: Config) -> IO(Unit):
  do IO<Unit>:
    listener : Listener <- IO.try(Listener, TCP.listen("127.0.0.1", Config.port(cfg)))
    IO.print("aither console: " ++ Config.facts(cfg))
    IO.print("http://127.0.0.1:" ++ U32.show(Config.port(cfg)) ++ "/" ++
      Bool.pick(String, Config.open(cfg), "", "?token=" ++ Config.token(cfg)))
    Server.loop(4294967295n, listener, cfg)

def Run.id(res: Res(U32)) -> U32:
  match res:
    case Fail{e}:
      0
    case Done{id}:
      id

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    a : Res(U32) <- IO.random_u32()
    b : Res(U32) <- IO.random_u32()
    Main.start(Config.new(List.drop(&2, String, Args.data(args), 1n),
      U32.show(Run.id(a)) ++ U32.show(Run.id(b))))
