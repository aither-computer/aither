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
import ../track/run.bend as R
import ./server.bend as Sv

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

def Start.of(r: R.Try(Sv.Config)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.die(Unit, 1, "no run to serve: " ++ R.Error.show(e) ++
        ". Train and save a run, or give --runs and --run.")
    case Done{+cfg}:
      Sv.Main.start(cfg)

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = Args.data(raw)
    r : R.Try(Sv.Config) <- Sv.Serve.load(
      Maybe.default(&2, String, Args.flag(args, "--runs", False{}), "runs"),
      Maybe.default(&2, String, Args.flag(args, "--run", False{}), ""),
      Maybe.default(&2, U32, U32.read(Maybe.default(&2, String,
        Args.flag(args, "--port", False{}), "8200")), 8200))
    Start.of(r)
