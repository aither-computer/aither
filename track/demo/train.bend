# Trains a classifier on Iris and records the run.
#
#   bend track/demo/train.bend -- runs
#
# Run it from the root of the repository. It prints the id of the run and
# the classes of the 30 test rows. predict.bend loads the model of the run
# again and must print the same classes.

import Base
import ../../frame/frame.bend as F
import ../../frame/file.bend as Files
import ../../frame/learn.bend as Adapt
import ../../learn/learn.bend as L
import ../run.bend as R
import ../track.bend as K
import ./common.bend as D

def config() -> L.Config:
  L.Config{3n, 500n, 0.1}

def text(r: L.Try(String)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ L.Error.show(e)
    case Done{s}:
      s

# The run of a fit, with the accuracy on the test rows.
def record(run: R.Run, +fit: L.Fit, +s: L.Split) -> L.Try(R.Run):
  do L.Try<R.Run>:
    acc : F32 <- L.Model.accuracy(L.Fit.model(fit), L.Split.test(s))
    return R.Run.metric(R.Run.text(K.Track.fit(run, config(), fit), "data",
      "examples/iris.csv"), "accuracy", 500n, acc)

def saved(r: R.Try(Unit)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ R.Error.show(e)
    case Done{u}:
      "saved"

def finish(+dir: String, r: L.Try(R.Run), +classes: String) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print("error: " ++ L.Error.show(e))
    case Done{+run}:
      do IO<Unit>:
        s : R.Try(Unit) <- K.Track.save(dir, run)
        IO.print("run " ++ R.Run.id(run) ++ ": " ++ saved(s))
        IO.print("classes " ++ classes)

# The classes of the test rows, as text.
def classes(+fit: L.Fit, +s: L.Split) -> L.Try(String):
  do L.Try<String>:
    ps : List<&2, U32> <- D.Predict.test(L.Fit.model(fit), s)
    return D.Classes.show(ps)

def go.fit(+dir: String, run: R.Run, +s: L.Split, r: L.Try(L.Fit)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print("error: " ++ L.Error.show(e))
    case Done{+fit}:
      finish(dir, record(run, fit, s), text(classes(fit, s)))

def go(+dir: String, run: R.Run, split: L.Try(L.Split)) -> IO(Unit):
  match split:
    case Fail{e}:
      IO.print("error: " ++ L.Error.show(e))
    case Done{+s}:
      go.fit(dir, run, s, L.Model.fit(config(), L.Split.train(s)))

def names(r: F.Try(F.Codes)) -> List<&2, String>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{c}:
      F.Codes.names(c)

# The run gets the class names of the target column, so that a server can
# name each class.
def go.frame(+dir: String, run: R.Run, r: F.Try(F.Frame)) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.print("error: " ++ F.Error.show(e))
    case Done{+f}:
      go(dir, R.Run.classes(run, names(F.Frame.codes(f, "target"))),
        D.Iris.split(Adapt.Data.frame(f, "target")))

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    +dir : String = D.Args.at(args, 0n, "runs")
    run : R.Run <- K.Track.start("iris softmax")
    f : F.Try(F.Frame) <- Files.Frame.load("examples/iris.csv")
    go.frame(dir, run, f)
