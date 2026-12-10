# Times a training run: n rows of 4 features and 3 classes, a count of
# steps. With "fwd", times only the forward pass, that many times.
#
#   bend learn/bench/train.bend -o train
#   ./train 10000 1000
#   ./train 10000 1000 --threads 4
#   ./train 10000 1000 fwd --threads 4

import Base
import ../learn.bend as L
import ../../tensor/tensor.bend as T

def noise(n: Nat, +seed: U32) -> List<&2, F32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +next = ((seed * 1103515245 : U32) + 12345 : U32)
      (U32.to_f32(((next >> 16n : U32) .&. 255 : U32)) / 255.0 : F32) <> noise(p, next)

# n examples: the class is the row number modulo 3, and the first feature
# leans to the class, so the loss falls.
def rows(n: Nat, +i: U32, xs: List<&2, List<&2, F32>>) -> List<&2, L.Example>:
  match n xs:
    case 1n+p +x <> t:
      +y = (i % 3 : U32)
      L.Example{(T.Rows.head(x) + U32.to_f32(y) : F32) <> List.tail(&2, F32, x), y} <> rows(p, (i + 1 : U32), t)
    case _ _:
      Nil{}

def data(xs: List<String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> data(t)

def arg(args: List<&2, String>, n: Nat, other: String) -> String:
  match args n:
    case Nil{} _:
      other
    case h <> t 0n:
      h
    case h <> t 1n+p:
      arg(t, p, other)

# The forward pass k times, on weights that are not zero.
def fwds(k: Nat, +depth: Nat, +x: List<&2, List<&2, F32>>, +w: List<&2, List<&2, F32>>, +b: List<&2, F32>, acc: F32) -> F32:
  match k:
    case 0n:
      acc
    case 1n+p:
      fwds(p, depth, x, w, b, (acc + T.Vec.sum(T.Rows.flat(L.Fwd.par(depth, x, w, b)), 0.0) : F32))

def fit(+n: Nat, steps: Nat, +xs: List<&2, L.Example>) -> F32:
  +f = L.Fit.train(3n, steps, 0.1, 4n, xs)
  (T.Vec.sum(T.Tensor.data(L.Model.w(L.Fit.model(f))), 0.0) + T.Rows.head(L.Fit.losses(f)) : F32)

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = data(raw)
    +n : Nat = Maybe.default(&2, Nat, Nat.read(arg(args, 1n, "10000")), 10000n)
    +steps : Nat = Maybe.default(&2, Nat, Nat.read(arg(args, 2n, "1000")), 1000n)
    +xs : List<&2, L.Example> = rows(n, 0, T.Rows.of(n, 4n, noise(Nat.mul(n, 4n), 1)))
    fwd : Bool = String.eq(arg(args, 3n, "fit"), "fwd")
    +x : List<&2, List<&2, F32>> = L.Ex.xs(xs)
    IO.print("rows " ++ Nat.show(List.length(&2, L.Example, xs)))
    start : Nat <- IO.now()
    sum : F32 = Bool.pick(Unit -> F32, fwd,
      u => fwds(steps, Maybe.default(&2, Nat, Nat.read(arg(args, 4n, "x")), T.Mat.depth(8n, n)), x, T.Rows.of(3n, 4n, noise(12n, 5)), noise(3n, 9), 0.0),
      u => fit(n, steps, xs))(Unit{})
    IO.print("checksum " ++ F32.show(sum))
    end : Nat <- IO.now()
    IO.print(Nat.show(Nat.sub(end, start)) ++ " ms")
