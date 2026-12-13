# The parts that train.bend and predict.bend share: the arguments, the Iris
# test rows and the text of a list of classes.

import Base
import ../../frame/frame.bend as F
import ../../frame/learn.bend as Adapt
import ../../learn/learn.bend as L
import ../../tensor/tensor.bend as T

def Args.data(xs: List<String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> Args.data(t)

# The argument at place n after the program name, or a default.
def Args.at(args: List<String>, n: Nat, default: String) -> String:
  Maybe.default(&2, String, List.get(&2, String, Args.data(args), 1n+n), default)

def Iris.examples(r: F.Try(F.Frame)) -> L.Try(List<&2, L.Example>):
  match r:
    case Fail{e}:
      Fail{L.Table{F.Error.show(e)}}
    case Done{+f}:
      Adapt.Data.frame(f, "target")

# The same split as the check of learn: 30 test rows, seed 7.
def Iris.split(r: L.Try(List<&2, L.Example>)) -> L.Try(L.Split):
  match r:
    case Fail{e}:
      Fail{e}
    case Done{xs}:
      Done{L.Split.of(xs, 30n, 7)}

def Classes.list(ps: List<&2, U32>) -> List<&2, String>:
  match ps:
    case Nil{}:
      Nil{}
    case h <> t:
      U32.show(h) <> Classes.list(t)

def Classes.show(ps: List<&2, U32>) -> String:
  String.join(Classes.list(ps), " ")

# The classes that the model gives to the test rows.
def Predict.test(m: L.Model, s: L.Split) -> L.Try(List<&2, U32>):
  do L.Try<List<&2, U32>>:
    x : T.Tensor <- L.Model.features(L.Split.test(s))
    L.Model.predict(m, x)
