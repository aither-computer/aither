# The run-time checks of the track package. Run from the root of the
# repository: bend track/check.bend
#
# The checks write runs to /tmp/aither-track-check, and train a classifier
# on examples/iris.csv: the model that a run gives back must make the same
# predictions as the model of the fit.

import Base
import ../frame/frame.bend as F
import ../frame/file.bend as Files
import ../frame/learn.bend as Adapt
import ../learn/learn.bend as L
import ../tensor/tensor.bend as T
import ./run.bend as R
import ./track.bend as K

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

def fails(r: R.Try(R.Run)) -> Bool:
  match r:
    case Fail{e}:
      True{}
    case Done{x}:
      False{}

# A run with text that CSV must quote, and numbers of each kind.
def small() -> R.Run:
  R.Run.tensor(
    R.Run.series(
      R.Run.text(R.Run.num(R.Run.new("r1", "a, \"quoted\"\nname", Nat.mul(1796000n, 1000000n)),
        "rate", 0.1), "note", "line one\nline two, with a comma"),
      "loss", [1.0986116, F32.neg(0.000123), 3.4e38, 0.0]),
    "w", T.Tensor{[2n, 3n], [1.0, F32.neg(2.5), 0.333333, 7.0, 8.0, F32.neg(9.0)]})

# The text of a run that was written and read: the same text again.
def again(r: R.Try(R.Run), text: String) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{run}:
      String.eq(R.Run.write(run), text)

def last_loss(ms: List<&2, R.Metric>) -> Bool:
  match ms:
    case R.Metric{n, s, v} <> Nil{}:
      Bool.and(Bool.and(String.eq(n, "loss"), Nat.is_eq(s, 3n)), F32.is_eq(v, 0.0))
    case _:
      False{}

def checks() -> List<&2, Check>:
  [
    Check{"each number of a run comes back from its text", R.Run.exact(small())},
    Check{"a run that is written and read does not change", again(R.Run.read(R.Run.write(small())), R.Run.write(small()))},
    Check{"the last metric of each name", last_loss(R.Run.lasts(small()))},
    Check{"a series has one metric for each value", Nat.is_eq(List.length(&2, R.Metric, R.Run.metrics(small())), 4n)},
    Check{"read refuses a file with no run row", fails(R.Run.read("\"param\",\"a\",\"num\",\"1\"\n"))},
    Check{"read refuses a number that is not a number", fails(R.Run.read("\"run\",\"r\",\"n\",\"1\"\n\"metric\",\"loss\",\"0\",\"x\"\n"))},
    Check{"read refuses a row of an other kind", fails(R.Run.read("\"run\",\"r\",\"n\",\"1\"\n\"other\",\"a\"\n"))},
    Check{"an index keeps each id one time", Nat.is_eq(List.length(&2, String, K.Index.add(K.Index.add(["a"], "b"), "b")), 2n)}
  ]

# Iris
# ----

def dir() -> String:
  "/tmp/aither-track-check"

def iris_config() -> L.Config:
  L.Config{3n, 100n, 0.1}

def predictions(r: L.Try(List<&2, U32>)) -> List<&2, U32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{ps}:
      ps

def predict.on(m: L.Model, r: L.Try(T.Tensor)) -> List<&2, U32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{x}:
      predictions(L.Model.predict(m, x))

def predict(m: L.Model, +xs: List<&2, L.Example>) -> List<&2, U32>:
  predict.on(m, L.Model.features(xs))

def same.model(r: R.Try(L.Model), +m: L.Model, +xs: List<&2, L.Example>) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{back}:
      Bool.and(Nat.is_eq(List.length(&2, U32, predict(m, xs)), List.length(&2, L.Example, xs)),
        U32s.eq(predict(back, xs), predict(m, xs)))

# The checks of a run that was saved and loaded again.
def loaded(r: R.Try(R.Run), +text: String, +m: L.Model, +xs: List<&2, L.Example>) ->
  List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"the run loads: " ++ R.Error.show(e), False{}}]
    case Done{+run}:
      [
        Check{"the loaded run is the saved run", String.eq(R.Run.write(run), text)},
        Check{"the model of the loaded run makes the same predictions", same.model(K.Track.model(run), m, xs)}
      ]

def saved(r: R.Try(Unit)) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{u}:
      True{}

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

def iris_run(+fit: L.Fit, +xs: List<&2, L.Example>) -> IO(List<&2, Check>):
  do IO<List<&2, Check>>:
    gone : Result<&1, &1, U32 & String, U32 & (String & String)> <- Process.run("rm", ["-rf", dir()], "", 4096, 10000)
    +run : R.Run = K.Track.fit(R.Run.new("iris-1", "iris softmax", Nat.mul(1796000n, 1000000n)), iris_config(), fit)
    first : R.Try(Unit) <- K.Track.save(dir(), run)
    second : R.Try(Unit) <- K.Track.save(dir(), run)
    back : R.Try(R.Run) <- K.Track.load(dir(), "iris-1")
    ids : List<&2, String> <- K.Track.ids(dir())
    +list : String <- K.Track.list(dir())
    return List.append(&2, Check, [
      Check{"the iris run has exact numbers", R.Run.exact(run)},
      Check{"the iris run is saved two times", Bool.and(saved(first), saved(second))},
      Check{"the index has the run one time", Nat.is_eq(List.length(&2, String, ids), 1n)},
      Check{"the list shows the run and its last loss: " ++ list, Bool.and(String.contains(list, "iris-1"), String.contains(list, "loss = "))}
    ], loaded(back, R.Run.write(run), L.Fit.model(fit), xs))

def iris_fit(r: L.Try(L.Fit), +xs: List<&2, L.Example>) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, Check>, [Check{"iris fit: " ++ L.Error.show(e), False{}}])
    case Done{fit}:
      iris_run(fit, xs)

def iris_split(+s: L.Split) -> IO(List<&2, Check>):
  iris_fit(L.Model.fit(iris_config(), L.Split.train(s)), L.Split.test(s))

def iris_examples(r: L.Try(List<&2, L.Example>)) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, Check>, [Check{"iris examples: " ++ L.Error.show(e), False{}}])
    case Done{xs}:
      iris_split(L.Split.of(xs, 30n, 7))

def iris(r: F.Try(F.Frame)) -> IO(List<&2, Check>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, Check>, [Check{"iris loads: " ++ F.Error.show(e), False{}}])
    case Done{+f}:
      iris_examples(Adapt.Data.frame(f, "target"))

def run() -> IO(U32):
  do IO<U32>:
    r : F.Try(F.Frame) <- Files.Frame.load("examples/iris.csv")
    cs : List<&2, Check> <- iris(r)
    report(List.append(&2, Check, checks(), cs), 0)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
