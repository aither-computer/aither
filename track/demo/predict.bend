# Loads the model of a run and gives the classes of the Iris test rows.
#
#   bend track/demo/predict.bend -- runs [id]
#
# With no id, it takes the last run of the index.

import Base
import ../../frame/frame.bend as F
import ../../frame/file.bend as Files
import ../../learn/learn.bend as L
import ../run.bend as R
import ../track.bend as K
import ./common.bend as D

def classes.of(r: L.Try(List<&2, U32>)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ L.Error.show(e)
    case Done{ps}:
      D.Classes.show(ps)

def classes(m: R.Try(L.Model), split: L.Try(L.Split)) -> String:
  match m split:
    case Fail{e} _:
      "error: " ++ R.Error.show(e)
    case Done{_} Fail{e}:
      "error: " ++ L.Error.show(e)
    case Done{model} Done{s}:
      classes.of(D.Predict.test(model, s))

def model(r: R.Try(R.Run)) -> R.Try(L.Model):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{+run}:
      K.Track.model(run)

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    +all : List<&2, String> = D.Args.data(args)
    +dir : String = Maybe.default(&2, String, List.get(&2, String, all, 1n), "runs")
    ids : List<&2, String> <- K.Track.ids(dir)
    +id : String = Maybe.default(&2, String, List.get(&2, String, all, 2n),
      Maybe.default(&2, String, List.last(&2, String, ids), ""))
    r : R.Try(R.Run) <- K.Track.load(dir, id)
    f : F.Try(F.Frame) <- Files.Frame.load("examples/iris.csv")
    IO.print("run " ++ id)
    IO.print("classes " ++ classes(model(r), D.Iris.split(D.Iris.examples(f))))
