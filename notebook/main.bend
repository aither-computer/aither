# Aither Notebook: a notebook for Bend, written in Bend.
#
#   bend notebook/main.bend -o aither-notebook
#   ./aither-notebook examples/demo.bend --port 8888
#
# The server serves one notebook file to the browser on this machine. To
# run a cell it makes a Bend program from the cells, runs bend on it, and
# sends back the report.

import Base
import ./notebook.bend as N
import ./program.bend as P
import ./page.bend as G
import ./http.bend as H

# The result of an effect that can fail.
def Res(-A: Type) -> Type:
  Result<&1, &1, U32 & String, A>

# A socket, and the request that came on it.
def Got() -> Type:
  Socket & Maybe<&2, H.Request>

# path: the first notebook file. dir: its directory, which holds all the
# notebooks of the server. bend: the bend command. open: the server checks
# no token, because a proxy in front of it checks the users.
type Config is Data:
  Config{path: String, dir: String, name: String, token: String,
    bend: String, port: U32, open: Bool}

def Config.path(cfg: Config) -> String:
  match cfg:
    case Config{path, dir, name, token, bend, port, open}:
      path

def Config.dir(cfg: Config) -> String:
  match cfg:
    case Config{path, dir, name, token, bend, port, open}:
      dir

def Config.name(cfg: Config) -> String:
  match cfg:
    case Config{path, dir, name, token, bend, port, open}:
      name

def Config.token(cfg: Config) -> String:
  match cfg:
    case Config{path, dir, name, token, bend, port, open}:
      token

def Config.bend(cfg: Config) -> String:
  match cfg:
    case Config{path, dir, name, token, bend, port, open}:
      bend

def Config.port(cfg: Config) -> U32:
  match cfg:
    case Config{path, dir, name, token, bend, port, open}:
      port

def Config.open(cfg: Config) -> Bool:
  match cfg:
    case Config{path, dir, name, token, bend, port, open}:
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

def Args.file.put(skip: Bool, h: String, rest: Maybe<&2, String>) ->
  Maybe<&2, String>:
  match skip:
    case False{}:
      Some{h}
    case True{}:
      rest

# The first argument that is not a flag or the value of a flag. --open is
# a flag with no value.
def Args.file(args: List<&2, String>, prev: Bool) -> Maybe<&2, String>:
  match args:
    case Nil{}:
      None{}
    case +h <> t:
      +dash = String.starts_with(h, "--")
      Args.file.put(Bool.or(prev, dash), h,
        Args.file(t, Bool.and(dash, Bool.not(String.eq(h, "--open")))))

def Args.has(args: List<&2, String>, +flag: String) -> Bool:
  match args:
    case Nil{}:
      False{}
    case h <> t:
      Bool.or(String.eq(h, flag), Args.has(t, flag))

# The directory of a path. "." for a path with no directory.
def Path.dir(+path: String) -> String:
  +parts = String.split(path, '/')
  Bool.pick(String, String.contains(path, "/"),
    String.join(List.take(&2, String, parts,
      Nat.sub(List.length(&2, String, parts), 1n)), "/"),
    ".")

def Path.name(path: String) -> String:
  Maybe.default(&2, String, List.last(&2, String, String.split(path, '/')), "")

# args: the arguments after the program name. token: the token of the
# server, when the arguments give no --token.
def Config.new(+args: List<&2, String>, token: String) -> Config:
  +path = Maybe.default(&2, String, Args.file(args, False{}), "untitled.bend")
  Config{path, Path.dir(path), Path.name(path),
    Maybe.default(&2, String, Args.flag(args, "--token", False{}), token),
    Maybe.default(&2, String, Args.flag(args, "--bend", False{}), "bend"),
    Maybe.default(&2, U32, U32.read(Maybe.default(&2, String,
      Args.flag(args, "--port", False{}), "8888")), 8888),
    Args.has(args, "--open")}

# Notebook names
# --------------

def Name.char(+c: Char) -> Bool:
  Bool.or(Bool.or(Char.is_alpha(c), Char.is_digit(c)),
    Bool.or(Char.is_eq(c, '-'), Bool.or(Char.is_eq(c, '_'), Char.is_eq(c, '.'))))

def Name.chars(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{+c, t}:
      Bool.and(Name.char(c), Name.chars(t))

# The name of a notebook in the directory of the server: letters, digits,
# "-", "_" and ".", with ".bend" at the end and no "." at the start. So a
# name cannot leave the directory.
def Name.ok(+s: String) -> Bool:
  Bool.and(Bool.and(Name.chars(s), String.ends_with(s, ".bend")),
    Bool.not(String.starts_with(s, ".")))

# The notebook of a request: the parameter file, or the first notebook.
def Config.file(+cfg: Config, +query: String) -> String:
  +n = H.Http.param(query, "file")
  Bool.pick(String, String.is_empty(n), Config.name(cfg), n)

def Config.at(+cfg: Config, name: String) -> String:
  Config.dir(cfg) ++ "/" ++ name

# Files
# -----

def Fs.read.pick(res: Res(String)) -> Maybe<&2, String>:
  match res:
    case Fail{e}:
      None{}
    case Done{text}:
      Some{text}

def Fs.read.text(r: File & Res(String)) -> IO(Maybe<&2, String>):
  (file, res) = r
  IO.bind(Unit, Maybe<&2, String>, File.close(file),
    u => IO.pure(Maybe<&2, String>, Fs.read.pick(res)))

def Fs.read.open(res: Res(File)) -> IO(Maybe<&2, String>):
  match res:
    case Fail{e}:
      IO.pure(Maybe<&2, String>, None{})
    case Done{file}:
      IO.bind(File & Res(String), Maybe<&2, String>,
        File.read(file, 16777216), Fs.read.text)

# The text of a file. None when the file cannot be read.
def Fs.read(path: String) -> IO(Maybe<&2, String>):
  IO.bind(Res(File), Maybe<&2, String>, File.open(path, "r"), Fs.read.open)

def Fs.write.pick(res: Res(Unit)) -> Bool:
  match res:
    case Fail{e}:
      False{}
    case Done{u}:
      True{}

def Fs.write.done(r: File & Res(Unit)) -> IO(Bool):
  (file, res) = r
  IO.bind(Unit, Bool, File.close(file),
    u => IO.pure(Bool, Fs.write.pick(res)))

def Fs.write.open(text: String, res: Res(File)) -> IO(Bool):
  match res:
    case Fail{e}:
      IO.pure(Bool, False{})
    case Done{file}:
      IO.bind(File & Res(Unit), Bool, File.write(file, text), Fs.write.done)

# Writes the text to a file. False when the file cannot be written.
def Fs.write(path: String, text: String) -> IO(Bool):
  IO.bind(Res(File), Bool, File.open(path, "w"), Fs.write.open(text))

# Runs
# ----

# The notebook that a new file starts with.
def Start.text() -> String:
  "# %% [markdown]
# # A new notebook
#
# Each code cell is Bend code. A cell can use the defs of the cells above it.
# To see a value, give the cell a `main`. Press **Shift+Enter** to run a cell.

# %%
def double(x: U32) -> U32:
  (x * 2 : U32)

def main() -> U32:
  double(21)
"

def Run.id(res: Res(U32)) -> U32:
  match res:
    case Fail{e}:
      0
    case Done{id}:
      id

# The result of bend as the HTML of a report. ms: the time of the run.
def Run.report(prog: P.Prog, res: Res(U32 & (String & String)), ms: Nat) ->
  String:
  match res:
    case Fail{(code, message)}:
      G.Page.failure("The run did not complete: " ++ message)
    case Done{(status, (out, err))}:
      G.Page.report(P.Out.report(prog, status, out, err), ms)

# Runs cell k of the notebook in text. The program goes in a file beside
# the notebook, so that an import of a file near the notebook works.
def Run.cell(+cfg: Config, k: Nat, text: String) -> IO(String):
  +prog = P.Prog.build(N.Notebook.parse(text), k)
  do IO<String>:
    start : Nat <- IO.now()
    id : Res(U32) <- IO.random_u32()
    +file : String = Config.dir(cfg) ++ "/.nbrun-" ++ U32.show(Run.id(id)) ++ ".bend"
    made : Bool <- Fs.write(file, P.Prog.text(prog))
    res : Res(U32 & (String & String)) <- Process.run(Config.bend(cfg), [file], "", 8000000, 120000)
    gone : Res(U32 & (String & String)) <- Process.run("rm", ["-f", file], "", 4096, 10000)
    end : Nat <- IO.now()
    return Run.report(prog, res, Nat.sub(end, start))

def Files.put(keep: Bool, h: String, rest: List<&2, String>) -> List<&2, String>:
  match keep:
    case True{}:
      h <> rest
    case False{}:
      rest

def Files.keep(lines: List<&2, String>) -> List<&2, String>:
  match lines:
    case Nil{}:
      Nil{}
    case +h <> t:
      Files.put(Name.ok(h), h, Files.keep(t))

# The names of the notebooks in the directory, in the order of ls.
def Files.of(res: Res(U32 & (String & String))) -> List<&2, String>:
  match res:
    case Fail{e}:
      Nil{}
    case Done{(status, (out, err))}:
      Files.keep(String.lines(out))

def Files.list(+cfg: Config) -> IO(List<&2, String>):
  IO.bind(Res(U32 & (String & String)), List<&2, String>,
    Process.run("ls", ["-1", Config.dir(cfg)], "", 1000000, 10000),
    res => IO.pure(List<&2, String>, Files.of(res)))

# Routes
# ------

type Route is Data:
  Home{}
  Run{}
  Save{}
  Mark{}
  Cells{}
  New{}
  Lost{}

def Route.of(+method: String, +path: String) -> Route:
  Bool.pick(Route, Bool.and(String.eq(method, "GET"), String.eq(path, "/")),
    Home{},
    Bool.pick(Route, Bool.not(String.eq(method, "POST")), Lost{},
      Bool.pick(Route, String.eq(path, "/run"), Run{},
        Bool.pick(Route, String.eq(path, "/save"), Save{},
          Bool.pick(Route, String.eq(path, "/markdown"), Mark{},
            Bool.pick(Route, String.eq(path, "/cells"), Cells{},
              Bool.pick(Route, String.eq(path, "/new"), New{}, Lost{})))))))

def Serve.home.page(+cfg: Config, +file: String, files: List<&2, String>,
  text: Maybe<&2, String>) -> String:
  H.Http.html(G.Page.html(Bool.pick(String, Config.open(cfg), "", Config.token(cfg)),
    file, files, N.Notebook.parse(Maybe.default(&2, String, text, Start.text()))))

def Serve.home(+cfg: Config, +file: String) -> IO(String):
  do IO<String>:
    files : List<&2, String> <- Files.list(cfg)
    text : Maybe<&2, String> <- Fs.read(Config.at(cfg, file))
    return Serve.home.page(cfg, file, files, text)

def Serve.save.done(ok: Bool) -> IO(String):
  IO.pure(String, Bool.pick(String, ok, H.Http.text("200 OK", "saved"),
    H.Http.text("500 Internal Server Error", "The file cannot be written.")))

def Serve.save(+cfg: Config, file: String, text: String) -> IO(String):
  IO.bind(Bool, String,
    Fs.write(Config.at(cfg, file), N.Notebook.print(N.Notebook.parse(text))),
    Serve.save.done)

def Serve.run(cfg: Config, k: Nat, text: String) -> IO(String):
  IO.bind(String, String, Run.cell(cfg, k, text),
    html => IO.pure(String, H.Http.html(html)))

def Serve.new.made(ok: Bool) -> IO(String):
  IO.pure(String, Bool.pick(String, ok, H.Http.text("200 OK", "made"),
    H.Http.text("500 Internal Server Error", "The file cannot be written.")))

def Serve.new.put(path: String, old: Maybe<&2, String>) -> IO(String):
  match old:
    case Some{t}:
      IO.pure(String, H.Http.text("409 Conflict", "A notebook with this name exists."))
    case None{}:
      IO.bind(Bool, String, Fs.write(path, Start.text()), Serve.new.made)

# Makes a new notebook. An existing file does not change.
def Serve.new(+cfg: Config, +name: String) -> IO(String):
  Bool.pick(Unit -> IO(String), Name.ok(name),
    u => IO.bind(Maybe<&2, String>, String, Fs.read(Config.at(cfg, name)),
      Serve.new.put(Config.at(cfg, name))),
    u => IO.pure(String, H.Http.text("400 Bad Request",
      "A name has letters, digits, -, _ and ., and ends with .bend.")))(Unit{})

def Serve.route(+cfg: Config, route: Route, +file: String, +query: String,
  body: String) -> IO(String):
  match route:
    case Home{}:
      Serve.home(cfg, file)
    case Run{}:
      Serve.run(cfg,
        Maybe.default(&2, Nat, Nat.read(H.Http.param(query, "cell")), 0n), body)
    case Save{}:
      Serve.save(cfg, file, body)
    case Mark{}:
      IO.pure(String, H.Http.html(G.Md.render(String.lines(body))))
    case Cells{}:
      IO.pure(String, H.Http.html(G.Page.cells(N.Notebook.parse(body))))
    case New{}:
      Serve.new(cfg, H.Http.param(query, "name"))
    case Lost{}:
      IO.pure(String, H.Http.text("404 Not Found", "not found"))

def Serve.checked(+cfg: Config, +method: String, +path: String,
  +query: String, body: String) -> IO(String):
  +file = Config.file(cfg, query)
  Bool.pick(Unit -> IO(String), Name.ok(file),
    u => Serve.route(cfg, Route.of(method, path), file, query, body),
    u => IO.pure(String, H.Http.text("400 Bad Request",
      "A notebook name has letters, digits, -, _ and ., and ends with .bend.")))(Unit{})

# The response to a request. Each request must have the token of the
# server: without it, a page of an other site could run code here. With
# --open, a proxy in front checks the users, and the server checks nothing.
def Serve.request(+cfg: Config, req: H.Request) -> IO(String):
  match req:
    case H.Request{+method, +path, +query, body}:
      Bool.pick(Unit -> IO(String),
        Bool.or(Config.open(cfg), String.eq(H.Http.param(query, "token"), Config.token(cfg))),
        u => Serve.checked(cfg, method, path, query, body),
        u => IO.pure(String, H.Http.text("403 Forbidden",
          "The token is not correct. Open the address that the notebook printed at its start.")))(Unit{})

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
  IO.bind(Got(), Unit, Server.read(512n, sock, Nil{}), Server.answer(cfg))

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

# Takes connections. Each one is its own computation, so cells run at the
# same time. fuel: the count of connections that the server takes.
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
    IO.print("Aither Notebook: " ++ Config.path(cfg))
    IO.print("http://127.0.0.1:" ++ U32.show(Config.port(cfg)) ++ "/" ++
      Bool.pick(String, Config.open(cfg), "", "?token=" ++ Config.token(cfg)))
    Server.loop(4294967295n, listener, cfg)

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    a : Res(U32) <- IO.random_u32()
    b : Res(U32) <- IO.random_u32()
    Main.start(Config.new(List.drop(&2, String, Args.data(args), 1n),
      U32.show(Run.id(a)) ++ U32.show(Run.id(b))))
