# The run-time checks of the learn package. Run from the root of the
# repository: bend learn/check.bend
#
# The checker does not compute F32 arithmetic, so a proof cannot state a
# probability or a loss. These checks compute the values. The last checks
# train a classifier on examples/iris.csv.

import Base
import ./learn.bend as L
import ../frame/frame.bend as F
import ../tensor/tensor.bend as T

type Check is Data:
  Check{name: String, ok: Bool}

def near(a: F32, b: F32) -> Bool:
  F32.is_lt(F32.abs((a - b : F32)), 0.0001)

def Vec.near(xs: List<&2, F32>, ys: List<&2, F32>) -> Bool:
  match xs ys:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(near(x, y), Vec.near(xt, yt))
    case _ _:
      False{}

def Vec.same(xs: List<&2, F32>, ys: List<&2, F32>) -> Bool:
  match xs ys:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(F32.is_eq(x, y), Vec.same(xt, yt))
    case _ _:
      False{}

def U32s.eq(a: List<&2, U32>, b: List<&2, U32>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(U32.is_eq(x, y), U32s.eq(xt, yt))
    case _ _:
      False{}

def U32s.sum(xs: List<&2, U32>, acc: U32) -> U32:
  match xs:
    case Nil{}:
      acc
    case h <> t:
      U32s.sum(t, (acc + h : U32))

def num(r: L.Try(F32)) -> F32:
  Result.default(&2, &1, L.Error, F32, r, F32.neg(1.0))

def fails(-A: Type, r: L.Try(A)) -> Bool:
  match r:
    case Fail{e}:
      True{}
    case Done{x}:
      False{}

# Small values
# ------------

def ex(x: List<&2, F32>, y: U32) -> L.Example:
  L.Example{x, y}

# Two rows, one for each class.
def two() -> List<&2, L.Example>:
  [ex([1.0, 0.0], 0), ex([0.0, 1.0], 1)]

def fit(cfg: L.Config, xs: List<&2, L.Example>) -> L.Try(L.Fit):
  L.Model.fit(cfg, xs)

def weights(r: L.Try(L.Fit)) -> List<&2, F32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{f}:
      T.Tensor.data(L.Model.w(L.Fit.model(f)))

def biases(r: L.Try(L.Fit)) -> List<&2, F32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{f}:
      T.Tensor.data(L.Model.b(L.Fit.model(f)))

def losses(r: L.Try(L.Fit)) -> List<&2, F32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{f}:
      L.Fit.losses(f)

# The loss of the model of a fit on the examples.
def loss_of(r: L.Try(L.Fit), xs: List<&2, L.Example>) -> F32:
  match r:
    case Fail{e}:
      F32.neg(1.0)
    case Done{f}:
      num(L.Model.loss(L.Fit.model(f), xs))

def last(xs: List<&2, F32>, x: F32) -> F32:
  match xs:
    case Nil{}:
      x
    case h <> t:
      last(t, h)

def ys_of(xs: List<&2, L.Example>) -> List<&2, U32>:
  L.Ex.ys(xs)

def classes(+n: Nat, +k: U32) -> List<&2, L.Example>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +c = U32.from_nat(p)
      ex([U32.to_f32(c)], U32.mod(c, k)) <> classes(p, k)

def split_sizes(+s: L.Split, train: Nat, test: Nat) -> Bool:
  Bool.and(Nat.is_eq(List.length(&2, L.Example, L.Split.train(s)), train),
    Nat.is_eq(List.length(&2, L.Example, L.Split.test(s)), test))

def gives(r: L.Try(List<&2, U32>), ys: List<&2, U32>) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{ps}:
      U32s.eq(ps, ys)

def predicts(r: L.Try(L.Fit), x: T.Tensor, ys: List<&2, U32>) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{f}:
      gives(L.Model.predict(L.Fit.model(f), x), ys)

def probs_data(r: L.Try(T.Tensor)) -> List<&2, F32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{t}:
      T.Tensor.data(t)

# The probabilities of the model of a fit for the rows of x.
def probs(r: L.Try(L.Fit), x: T.Tensor) -> List<&2, F32>:
  match r:
    case Fail{e}:
      Nil{}
    case Done{f}:
      probs_data(L.Model.probs(L.Fit.model(f), x))

def checks() -> List<&2, Check>:
  [
    Check{"softmax of [1, 2, 3]", Vec.near(L.Vec.softmax([1.0, 2.0, 3.0]), [0.09003057, 0.24472847, 0.66524096])},
    Check{"softmax of large numbers does not overflow", Vec.near(L.Vec.softmax([1000.0, 1000.0]), [0.5, 0.5])},
    Check{"argmax gives the first largest", U32.is_eq(L.Vec.argmax([0.1, 0.7, 0.2, 0.7]), 1)},
    Check{"one-hot", Vec.near(L.OneHot.of(3n, 2), [0.0, 0.0, 1.0])},
    Check{"one step of gradient descent", Vec.near(weights(fit(L.Config{2n, 1n, 1.0}, two())), [0.25, F32.neg(0.25), F32.neg(0.25), 0.25])},
    Check{"one step keeps the biases at 0 for balanced classes", Vec.near(biases(fit(L.Config{2n, 1n, 1.0}, two())), [0.0, 0.0])},
    Check{"the first loss is log 2", Vec.near(losses(fit(L.Config{2n, 2n, 1.0}, two())), [0.6931472, 0.474077])},
    Check{"Model.loss is the loss of the next step", near(loss_of(fit(L.Config{2n, 1n, 1.0}, two()), two()), 0.474077)},
    Check{"a fit predicts its two rows", predicts(fit(L.Config{2n, 20n, 1.0}, two()), T.Tensor{[2n, 2n], [1.0, 0.0, 0.0, 1.0]}, [0, 1])},
    Check{"probabilities after one step", Vec.near(probs(fit(L.Config{2n, 1n, 1.0}, two()), T.Tensor{[2n, 2n], [1.0, 0.0, 0.0, 1.0]}), [0.62245935, 0.37754068, 0.37754068, 0.62245935])},
    Check{"fit refuses no rows", fails(L.Fit, fit(L.Config{2n, 1n, 1.0}, Nil{}))},
    Check{"fit refuses a class that is not less than the count", fails(L.Fit, fit(L.Config{1n, 1n, 1.0}, two()))},
    Check{"fit refuses rows of different widths", fails(L.Fit, fit(L.Config{2n, 1n, 1.0}, [ex([1.0], 0), ex([1.0, 2.0], 1)]))},
    Check{"data refuses a count of classes that differs", fails(List<&2, L.Example>, L.Data.of(T.Tensor{[2n, 1n], [1.0, 2.0]}, [0]))},
    Check{"split gives 3 test rows and 7 training rows", split_sizes(L.Split.of(classes(10n, 3), 3n, 5), 7n, 3n)},
    Check{"shuffle keeps each row", U32.is_eq(U32s.sum(ys_of(L.Shuffle.of(classes(50n, 7), 9)), 0), U32s.sum(ys_of(classes(50n, 7)), 0))},
    Check{"the same seed gives the same order", U32s.eq(ys_of(L.Shuffle.of(classes(50n, 7), 9)), ys_of(L.Shuffle.of(classes(50n, 7), 9)))},
    Check{"an other seed gives an other order", Bool.not(U32s.eq(ys_of(L.Shuffle.of(classes(50n, 7), 9)), ys_of(L.Shuffle.of(classes(50n, 7), 10))))}
  ]

# Iris
# ----

def iris_config() -> L.Config:
  L.Config{3n, 500n, 0.1}

def iris_fit(+s: L.Split) -> L.Try(L.Fit):
  L.Model.fit(iris_config(), L.Split.train(s))

def fit_weights(f: L.Fit) -> List<&2, F32>:
  T.Tensor.data(L.Model.w(L.Fit.model(f)))

def first(xs: List<&2, F32>) -> F32:
  T.Rows.head(xs)

def iris_fitted(+xs: List<&2, L.Example>, +s: L.Split, r: L.Try(L.Fit)) ->
  List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"iris fit: " ++ L.Error.show(e), False{}}]
    case Done{+f}:
      +acc = num(L.Model.accuracy(L.Fit.model(f), L.Split.test(s)))
      +ls = L.Fit.losses(f)
      [
        Check{"iris splits into 120 training rows and 30 test rows", split_sizes(s, 120n, 30n)},
        Check{"iris fit has one loss for each step", Nat.is_eq(List.length(&2, F32, ls), 500n)},
        Check{"iris loss at the last step is less than at the first: " ++ F32.show(first(ls)) ++ " to " ++ F32.show(last(ls, 0.0)), F32.is_lt(last(ls, 0.0), first(ls))},
        Check{"iris accuracy on the test rows is above 0.9: " ++ F32.show(acc), F32.is_gt(acc, 0.9)},
        Check{"iris: the same seed gives the same weights", Vec.same(fit_weights(f), weights(iris_fit(L.Split.of(xs, 30n, 7))))},
        Check{"iris: an other seed gives other weights", Bool.not(Vec.same(fit_weights(f), weights(iris_fit(L.Split.of(xs, 30n, 8)))))}
      ]

def iris_with(+xs: List<&2, L.Example>) -> List<&2, Check>:
  +s = L.Split.of(xs, 30n, 7)
  iris_fitted(xs, s, iris_fit(s))

def iris_of(r: L.Try(List<&2, L.Example>)) -> List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"iris examples: " ++ L.Error.show(e), False{}}]
    case Done{xs}:
      iris_with(xs)

def iris(r: F.Try(F.Frame)) -> List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"iris loads: " ++ F.Error.show(e), False{}}]
    case Done{+f}:
      iris_of(L.Data.frame(f, "target"))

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

def run() -> IO(U32):
  do IO<U32>:
    r : F.Try(F.Frame) <- F.Frame.load("examples/iris.csv")
    report(List.append(&2, Check, checks(), iris(r)), 0)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
