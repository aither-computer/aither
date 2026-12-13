# Adapt a frame to the input of the classifier. The learning package
# only needs tensors and class numbers.
import Base
import ./frame.bend as F
import ../learn/learn.bend as L
import ../tensor/tensor.bend as T

# The result of a frame operation, as a result of learn.
def Try.frame(-A: Type, r: F.Try(A)) -> L.Try(A):
  match r:
    case Fail{e}:
      Fail{L.Table{F.Error.show(e)}}
    case Done{x}:
      Done{x}

# The examples of a frame: the features are the number columns, and the
# class is the class number of the text column target.
def Data.frame(+f: F.Frame, target: String) -> L.Try(List<&2, L.Example>):
  do L.Try<List<&2, L.Example>>:
    x : T.Tensor <- Try.frame(T.Tensor, F.Frame.tensor(F.Frame.nums(f)))
    c : F.Codes <- Try.frame(F.Codes, F.Frame.codes(f, target))
    L.Data.of(x, F.Codes.list(c))
