# The model server: predictions from the model of a recorded run.
#
#   bend serve/main.bend -o aither-serve
#   ./aither-serve --runs runs --run <id> --port 8200
#
# With no --run, it serves the last run of the index. It listens on
# 127.0.0.1 only and checks no token (AIT-48: no authentication yet).
#
#   GET  /health    ok
#   GET  /          the run, the count of features and the class names
#   POST /predict   one row of features on each line (CSV); JSON answers

import Base
import ../http/http.bend as H
import ../http/server.bend as S
import ../learn/learn.bend as L
import ../track/run.bend as R
import ../track/track.bend as K
import ./serve.bend as V

# The model and the names of its classes, loaded at the start.
type Config is Data:
  Config{run: String, model: L.Model, names: List<&2, String>, port: U32}

def Config.port(c: Config) -> U32:
  match c:
    case Config{run, model, names, port}:
      port

def Config.run(c: Config) -> String:
  match c:
    case Config{run, model, names, port}:
      run

def json(status: String, body: String) -> String:
  H.Http.response(status, "application/json", body)

def Serve.predict.of(run: String, r: V.Try(List<&2, V.Answer>)) -> String:
  match r:
    case Fail{e}:
      json("400 Bad Request", V.Reply.error(e))
    case Done{xs}:
      json("200 OK", V.Reply.json(run, xs))

def Serve.predict(c: Config, body: String) -> String:
  match c:
    case Config{+run, +model, +names, port}:
      Serve.predict.of(run, V.Predict.body(model, names, body))

def Serve.home(c: Config) -> String:
  match c:
    case Config{run, +model, names, port}:
      json("200 OK", V.Reply.model(run, model, names))

def Route.of(+method: String, +path: String) -> Nat:
  Bool.pick(Nat, String.eq(path, "/health"), 1n,
    Bool.pick(Nat, Bool.and(String.eq(method, "GET"), String.eq(path, "/")), 2n,
      Bool.pick(Nat, Bool.and(String.eq(method, "POST"), String.eq(path, "/predict")), 3n, 0n)))

def Serve.route(+c: Config, route: Nat, body: String) -> String:
  match route:
    case 1n:
      H.Http.text("200 OK", "ok")
    case 2n:
      Serve.home(c)
    case 3n:
      Serve.predict(c, body)
    case _:
      json("404 Not Found", "{\"error\":\"not found: use GET /health, GET / or POST /predict\"}\n")

def Serve.request(+c: Config, req: H.Request) -> IO(String):
  match req:
    case H.Request{+method, +path, query, body}:
      IO.pure(String, Serve.route(c, Route.of(method, path), body))

# Takes connections. fuel: the count of connections that the server takes.
def Server.loop(fuel: Nat, listener: Listener, +cfg: Config) -> IO(Unit):
  match fuel:
    case 0n:
      Listener.close(listener)
    case 1n+p:
      IO.bind(Listener & S.Res(Socket), Unit, TCP.accept(listener),
        r => S.Server.accept(16n, req => Serve.request(cfg, req), r,
          l => Server.loop(p, l, cfg)))

def Main.start(+cfg: Config) -> IO(Unit):
  do IO<Unit>:
    listener : Listener <- IO.try(Listener, TCP.listen("127.0.0.1", Config.port(cfg)))
    IO.print("aither serve: run " ++ Config.run(cfg))
    IO.print("http://127.0.0.1:" ++ U32.show(Config.port(cfg)) ++ "/predict")
    Server.loop(4294967295n, listener, cfg)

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

def Start.model(+id: String, +run: R.Run, +port: U32, m: R.Try(L.Model)) -> IO(Unit):
  match m:
    case Fail{e}:
      IO.die(Unit, 1, "the run " ++ id ++ " has no model: " ++ R.Error.show(e))
    case Done{+model}:
      Main.start(Config{id, model, R.Run.class_names(run), port})

def Start.run(+id: String, +port: U32, r: R.Try(R.Run)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.die(Unit, 1, "the run " ++ id ++ " cannot be loaded: " ++ R.Error.show(e))
    case Done{+run}:
      Start.model(id, run, port, K.Track.model(run))

def Start.id(+dir: String, +port: U32, +id: String) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.is_empty(id),
    u => IO.die(Unit, 1, "there is no run in " ++ dir ++ ": train and save one, or give --run"),
    u => IO.bind(R.Try(R.Run), Unit, K.Track.load(dir, id), r => Start.run(id, port, r)))(Unit{})

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = Args.data(raw)
    +dir : String = Maybe.default(&2, String, Args.flag(args, "--runs", False{}), "runs")
    +port : U32 = Maybe.default(&2, U32, U32.read(Maybe.default(&2, String,
      Args.flag(args, "--port", False{}), "8200")), 8200)
    ids : List<&2, String> <- K.Track.ids(dir)
    Start.id(dir, port, Maybe.default(&2, String, Args.flag(args, "--run", False{}),
      Maybe.default(&2, String, List.last(&2, String, ids), "")))
