# The HTTP part of the model server: the routes, the loop, and a server
# for one request (for a notebook cell). main.bend is the program.

import Base
import ../http/http.bend as H
import ../http/server.bend as S
import ../http/client.bend as Client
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

# Loading a run
# -------------

def Serve.config.of(+id: String, +run: R.Run, +port: U32, m: R.Try(L.Model)) -> R.Try(Config):
  match m:
    case Fail{e}:
      Fail{e}
    case Done{model}:
      Done{Config{id, model, R.Run.class_names(run), port}}

def Serve.load.run(+id: String, +port: U32, r: R.Try(R.Run)) -> R.Try(Config):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{+run}:
      Serve.config.of(id, run, port, K.Track.model(run))

def Serve.load.id(+dir: String, +which: String, +port: U32) -> IO(R.Try(Config)):
  Bool.pick(Unit -> IO(R.Try(Config)), String.is_empty(which),
    u => IO.pure(R.Try(Config), Fail{R.NoFile{K.Track.index(dir)}}),
    u => IO.bind(R.Try(R.Run), R.Try(Config), K.Track.load(dir, which),
      r => IO.pure(R.Try(Config), Serve.load.run(which, port, r))))(Unit{})

# The settings of a server for the run id of the directory dir, or for
# the last run of its index when id is empty. With no run, the error
# names the index that is missing.
def Serve.load(+dir: String, +id: String, +port: U32) -> IO(R.Try(Config)):
  IO.bind(List<&2, String>, R.Try(Config), K.Track.ids(dir),
    ids => Serve.load.id(dir, Bool.pick(String, String.is_empty(id),
      Maybe.default(&2, String, List.last(&2, String, ids), ""), id), port))

# One request
# -----------

# Serves one request on 127.0.0.1:port in the background, sends the rows
# to POST /predict, and gives the answer. A server and its client in one
# program: a notebook cell can run it, and it ends after the answer.
def Serve.ask(+cfg: Config, rows: String) -> IO(Client.Try(Client.Reply)):
  do IO<Client.Try(Client.Reply)>:
    listener : Listener <- IO.try(Listener, TCP.listen("127.0.0.1", Config.port(cfg)))
    IO.spawn(Unit, Server.loop(1n, listener, cfg))
    Client.Client.post("127.0.0.1", Config.port(cfg), "/predict", rows)
