# Learning: a softmax classifier, trained by gradient descent.
#
# An Example is one row of features and its class. A Model has one row of
# weights for each class and one bias for each class. Model.fit trains a
# model from zero weights, with a fixed count of steps, and gives the loss
# of each step.
#
#   do Try<F32>:
#     xs : List<&2, Example> <- Data.frame(f, "target")
#     +s : Split = Split.of(xs, 30n, 7)
#     fit : Fit <- Model.fit(Config{3n, 500n, 0.1}, Split.train(s))
#     Model.accuracy(Fit.model(fit), Split.test(s))
#
# The functions are pure. The gradient of the loss is written by hand.

import Base
import ../frame/frame.bend as F
import ../tensor/tensor.bend as T

# A list of numbers.
def Vec() -> Data:
  List<&2, F32>

# A list of rows of numbers.
def Mat() -> Data:
  List<&2, List<&2, F32>>

# One row of features and its class, a number from 0.
type Example is Data:
  Example{x: List<&2, F32>, y: U32}

type Error is Data:
  NoRows{}
  Shape{message: String}
  Table{message: String}
  Labels{rows: Nat, labels: Nat}
  Width{row: Nat, want: Nat, got: Nat}
  Class{row: Nat, label: U32, classes: Nat}

# Results
# -------

# The result of an operation that can fail. It is a monad: use it in a
# `do Try<A>:` block.
def Try(-A: Type) -> Type:
  Result<&2, &1, Error, A>

def Try.pure(-A: Type, x: A) -> Try(A):
  Done{x}

def Try.bind(-A: Type, -B: Type, m: Try(A), f: A -> Try(B)) -> Try(B):
  match m:
    case Fail{e}:
      Fail{e}
    case Done{x}:
      f(x)

# The result of a tensor operation, as a result of this package.
def Try.tensor(-A: Type, r: T.Try(A)) -> Try(A):
  match r:
    case Fail{e}:
      Fail{Shape{T.Error.show(e)}}
    case Done{x}:
      Done{x}

# The result of a frame operation, as a result of this package.
def Try.frame(-A: Type, r: F.Try(A)) -> Try(A):
  match r:
    case Fail{e}:
      Fail{Table{F.Error.show(e)}}
    case Done{x}:
      Done{x}

# Random numbers
# --------------

# The next state of a linear congruential generator. Each state from 0 to
# 2^32 - 1 comes one time in a cycle.
def Rng.next(s: U32) -> U32:
  ((s * 1664525 : U32) + 1013904223 : U32)

# Examples
# --------

def Ex.x(e: Example) -> Vec():
  match e:
    case Example{x, y}:
      x

def Ex.y(e: Example) -> U32:
  match e:
    case Example{x, y}:
      y

def Ex.xs(es: List<&2, Example>) -> Mat():
  match es:
    case Nil{}:
      Nil{}
    case h <> t:
      Ex.x(h) <> Ex.xs(t)

def Ex.ys(es: List<&2, Example>) -> List<&2, U32>:
  match es:
    case Nil{}:
      Nil{}
    case h <> t:
      Ex.y(h) <> Ex.ys(t)

def Data.zip(rows: Mat(), ys: List<&2, U32>) -> List<&2, Example>:
  match rows ys:
    case r <> rt y <> yt:
      Example{r, y} <> Data.zip(rt, yt)
    case _ _:
      Nil{}

def Data.of.go(r: T.Try(Mat()), +ys: List<&2, U32>) -> Try(List<&2, Example>):
  match r:
    case Fail{e}:
      Fail{Shape{T.Error.show(e)}}
    case Done{+rows}:
      +n = List.length(&2, List<&2, F32>, rows)
      +m = List.length(&2, U32, ys)
      Bool.pick(Unit -> Try(List<&2, Example>), Nat.is_eq(n, m),
        u => Done{Data.zip(rows, ys)},
        u => Fail{Labels{n, m}})(Unit{})

# The examples of a matrix of features, with one class for each row.
def Data.of(x: T.Tensor, +y: List<&2, U32>) -> Try(List<&2, Example>):
  Data.of.go(T.Tensor.rows(x), y)

# The examples of a frame: the features are the number columns, and the
# class is the class number of the text column target.
def Data.frame(+f: F.Frame, target: String) -> Try(List<&2, Example>):
  do Try<List<&2, Example>>:
    x : T.Tensor <- Try.frame(T.Tensor, F.Frame.tensor(F.Frame.nums(f)))
    c : F.Codes <- Try.frame(F.Codes, F.Frame.codes(f, target))
    Data.of(x, F.Codes.list(c))

# The first problem of a row: a width that is not d, or a class that is
# not less than k. Else the problem of the rows after it.
def Data.bad(okw: Bool, okc: Bool, +row: Nat, +d: Nat, +w: Nat, +y: U32,
  +k: Nat, rest: Maybe<&2, Error>) -> Maybe<&2, Error>:
  match okw okc:
    case False{} _:
      Some{Width{row, d, w}}
    case True{} False{}:
      Some{Class{row, y, k}}
    case True{} True{}:
      rest

# The first row of xs that does not have d features and a class less
# than k. row: the number of the first row of xs.
def Data.check(xs: List<&2, Example>, +d: Nat, +k: Nat, +row: Nat) ->
  Maybe<&2, Error>:
  match xs:
    case Nil{}:
      None{}
    case Example{+x, +y} <> t:
      +w = List.length(&2, F32, x)
      Data.bad(Nat.is_eq(w, d), Nat.is_lt(U32.to_nat(y), k), row, d, w, y, k,
        Data.check(t, d, k, 1n+row))

# Shuffle and split
# -----------------

# An example with a random key.
type Keyed is Data:
  Keyed{key: U32, ex: Example}

def Keyed.key(k: Keyed) -> U32:
  match k:
    case Keyed{key, ex}:
      key

# Each example with the next state of the generator as its key.
def Shuffle.keys(xs: List<&2, Example>, s: U32) -> List<&2, Keyed>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      +n = Rng.next(s)
      Keyed{n, h} <> Shuffle.keys(t, n)

# rest: k inserted in t.
def Sort.put(c: Bool, k: Keyed, h: Keyed, t: List<&2, Keyed>,
  rest: List<&2, Keyed>) -> List<&2, Keyed>:
  match c:
    case True{}:
      k <> h <> t
    case False{}:
      h <> rest

# k in the list sorted by key, in its place by key.
def Sort.insert(+k: Keyed, xs: List<&2, Keyed>) -> List<&2, Keyed>:
  match xs:
    case Nil{}:
      [k]
    case +h <> +t:
      Sort.put(U32.is_le(Keyed.key(k), Keyed.key(h)), k, h, t,
        Sort.insert(k, t))

# The list sorted by key.
def Sort.all(xs: List<&2, Keyed>) -> List<&2, Keyed>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      Sort.insert(h, Sort.all(t))

def Shuffle.strip(xs: List<&2, Keyed>) -> List<&2, Example>:
  match xs:
    case Nil{}:
      Nil{}
    case Keyed{k, e} <> t:
      e <> Shuffle.strip(t)

# The examples in a random order. The same seed gives the same order.
def Shuffle.of(xs: List<&2, Example>, seed: U32) -> List<&2, Example>:
  Shuffle.strip(Sort.all(Shuffle.keys(xs, seed)))

# A training set and a test set.
type Split is Data:
  Split{train: List<&2, Example>, test: List<&2, Example>}

def Split.train(s: Split) -> List<&2, Example>:
  match s:
    case Split{train, test}:
      train

def Split.test(s: Split) -> List<&2, Example>:
  match s:
    case Split{train, test}:
      test

# The examples in the order of the seed: the first n are the test set, the
# others are the training set.
def Split.of(xs: List<&2, Example>, +n: Nat, seed: U32) -> Split:
  +ys = Shuffle.of(xs, seed)
  Split{List.drop(&2, Example, ys, n), List.take(&2, Example, ys, n)}

# Rows of numbers
# ---------------

# The largest of m and the numbers of xs.
def Vec.max(xs: Vec(), m: F32) -> F32:
  match xs:
    case Nil{}:
      m
    case h <> t:
      Vec.max(t, F32.max(m, h))

# e to the power x - m, for each x.
def Vec.exps(xs: Vec(), +m: F32) -> Vec():
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      F32.exp((h - m : F32)) <> Vec.exps(t, m)

# The softmax: positive numbers with a sum of 1, in the order of the
# numbers. The largest number is subtracted first, so no exp overflows.
def Vec.softmax(+xs: Vec()) -> Vec():
  +e = Vec.exps(xs, Vec.max(xs, T.Rows.head(xs)))
  T.Vec.scale(e, (1.0 / T.Vec.sum(e, 0.0) : F32))

def Vec.argmax.go(xs: Vec(), +i: U32, +bi: U32, +bx: F32) -> U32:
  match xs:
    case Nil{}:
      bi
    case +h <> t:
      +up = F32.is_gt(h, bx)
      Vec.argmax.go(t, (i + 1 : U32), Bool.pick(U32, up, i, bi),
        Bool.pick(F32, up, h, bx))

# The place of the largest number. The first one, when two are equal.
def Vec.argmax(xs: Vec()) -> U32:
  match xs:
    case Nil{}:
      0
    case h <> t:
      Vec.argmax.go(t, 1, 0, h)

# A list of k numbers: 1 at the place y, 0 at the other places.
def OneHot.go(k: Nat, +c: U32, +y: U32) -> Vec():
  match k:
    case 0n:
      Nil{}
    case 1n+p:
      Bool.pick(F32, U32.is_eq(c, y), 1.0, 0.0) <> OneHot.go(p, (c + 1 : U32), y)

def OneHot.of(k: Nat, y: U32) -> Vec():
  OneHot.go(k, 0, y)

def OneHot.rows(+k: Nat, ys: List<&2, U32>) -> Mat():
  match ys:
    case Nil{}:
      Nil{}
    case h <> t:
      OneHot.of(k, h) <> OneHot.rows(k, t)

def Rows.argmax(rows: Mat()) -> List<&2, U32>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      Vec.argmax(h) <> Rows.argmax(t)

def Rows.softmax(rows: Mat()) -> Mat():
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      Vec.softmax(h) <> Rows.softmax(t)

# The sum of each row.
def Rows.sums(rows: Mat()) -> Vec():
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      T.Vec.sum(h, 0.0) <> Rows.sums(t)

# The forward pass
# ----------------

# The probability of each class for the features r: the softmax of the
# score of each class. w: one row of weights for each class.
def Fwd.row(+w: Mat(), +b: Vec(), r: Vec()) -> Vec():
  Vec.softmax(T.Vec.zip(~F32.add, T.Mat.row(r, w), b))

def Fwd.seq(rows: Mat(), +w: Mat(), +b: Vec()) -> Mat():
  match rows:
    case Nil{}:
      Nil{}
    case r <> t:
      Fwd.row(w, b, r) <> Fwd.seq(t, w, b)

# The forward pass of the blocks of a tree, the two halves of each fork at
# the same time. Each block works on its own copy of the weights and of the
# biases, so the cores do not share the nodes of these lists: a shared node
# costs a count on each read (tensor/bench/README.md). The rows of two
# blocks are apart already.
def Fwd.tree(t: T.RowTree, +w: Mat(), +b: Vec()) -> Mat():
  match t:
    case T.RowBlock{rows}:
      Fwd.seq(rows, T.Rows.copy(w), T.Vec.copy(b))
    case T.RowFork{l, r}:
      x y = Fwd.tree(l, w, b) Fwd.tree(r, w, b)
      List.append(&2, List<&2, F32>, x, y)

# The forward pass, with the rows in two halves that run at the same time,
# to the given depth. The tree of blocks is made first: a parallel call
# whose arguments are calls does not spread over the cores (T.Mat.par).
def Fwd.par(+depth: Nat, +rows: Mat(), +w: Mat(), +b: Vec()) -> Mat():
  Fwd.tree(T.RowTree.of(depth, rows), w, b)

# How many times to divide n rows for the forward pass: each block keeps
# 1024 rows or more, and there are 16 blocks at most. A row of a model is
# little work, so a smaller block costs more in forks than it gains
# (learn/README.md).
def Fwd.depth(fuel: Nat, +n: Nat) -> Nat:
  match fuel:
    case 0n:
      0n
    case 1n+f:
      Bool.pick(Unit -> Nat, Nat.is_lt(n, 2048n),
        u => 0n,
        u => 1n+Fwd.depth(f, Nat.div(n, 2n)))(Unit{})

# The loss
# --------

# The sum of minus the log of the probability of the true class. ps: the
# probabilities of each row; ys: the true class of each row, one-hot.
def Loss.sum(ps: Mat(), ys: Mat(), acc: F32) -> F32:
  match ps ys:
    case p <> pt y <> yt:
      Loss.sum(pt, yt, (acc - F32.log(F32.max(T.Vec.dot(p, y, 0.0), 0.0000001)) : F32))
    case _ _:
      acc

# The gradient of the mean loss by the scores of each row: (p - y) / n.
# scale: 1 / n.
def Grad.diff(ps: Mat(), ys: Mat(), +scale: F32) -> Mat():
  match ps ys:
    case p <> pt y <> yt:
      T.Vec.scale(T.Vec.zip(~F32.sub, p, y), scale) <> Grad.diff(pt, yt, scale)
    case _ _:
      Nil{}

# w - rate * g
def Upd.vec(w: Vec(), g: Vec(), +rate: F32) -> Vec():
  T.Vec.zip(~F32.sub, w, T.Vec.scale(g, rate))

def Upd.rows(ws: Mat(), gs: Mat(), +rate: F32) -> Mat():
  match ws gs:
    case w <> wt g <> gt:
      Upd.vec(w, g, rate) <> Upd.rows(wt, gt, rate)
    case _ _:
      Nil{}

# Training
# --------

# The fixed values of a training run. scale: 1 / the count of rows. rows:
# the rows of features, cut in blocks for the forward pass; xc: the columns
# of features; y: the classes, one-hot.
type Ctx is Data:
  Ctx{rate: F32, scale: F32, rows: T.RowTree,
    xc: List<&2, List<&2, F32>>, y: List<&2, List<&2, F32>>}

# Weights: one row for each class. Biases: one for each class.
type Wts is Data:
  Wts{w: List<&2, List<&2, F32>>, b: List<&2, F32>}

# The loss of the weights before a step, and the weights after it.
type Step is Data:
  Step{loss: F32, next: Wts}

def Step.loss(s: Step) -> F32:
  match s:
    case Step{loss, next}:
      loss

def Step.next(s: Step) -> Wts:
  match s:
    case Step{loss, next}:
      next

# One step of gradient descent on all rows.
def Train.step(ctx: Ctx, wts: Wts) -> Step:
  match ctx wts:
    case Ctx{+rate, +scale, rows, xc, +y} Wts{+w, +b}:
      +p = Fwd.tree(rows, w, b)
      +g = T.Rows.transpose(List.length(&2, F32, b), Grad.diff(p, y, scale))
      Step{(Loss.sum(p, y, 0.0) * scale : F32),
        Wts{Upd.rows(w, T.Mat.seq(g, xc), rate), Upd.vec(b, Rows.sums(g), rate)}}

# The weights after a run, and the loss of each step.
type Run is Data:
  Run{wts: Wts, losses: List<&2, F32>}

def Run.losses(r: Run) -> Vec():
  match r:
    case Run{wts, losses}:
      losses

def Run.push(loss: F32, r: Run) -> Run:
  match r:
    case Run{wts, losses}:
      Run{wts, loss <> losses}

def Train.run(steps: Nat, +ctx: Ctx, wts: Wts) -> Run:
  match steps:
    case 0n:
      Run{wts, Nil{}}
    case 1n+p:
      +s = Train.step(ctx, wts)
      Run.push(Step.loss(s), Train.run(p, ctx, Step.next(s)))

# Models
# ------

# The settings of a training run: the count of classes, the count of
# steps and the learning rate.
type Config is Data:
  Config{classes: Nat, steps: Nat, rate: F32}

# w: a matrix with one row of weights for each class. b: a vector with one
# bias for each class.
type Model is Data:
  Model{w: T.Tensor, b: T.Tensor}

# A trained model and the loss of each step.
type Fit is Data:
  Fit{model: Model, losses: List<&2, F32>}

def Fit.model(f: Fit) -> Model:
  match f:
    case Fit{model, losses}:
      model

def Fit.losses(f: Fit) -> Vec():
  match f:
    case Fit{model, losses}:
      losses

def Fit.of(+k: Nat, +d: Nat, r: Run) -> Fit:
  match r:
    case Run{Wts{w, b}, losses}:
      Fit{Model{T.Tensor{[k, d], T.Rows.flat(w)}, T.Tensor{[k], b}}, losses}

# The fixed values of a run on rows with d features and k classes. The
# blocks of the rows are made once for all the steps.
def Fit.ctx(+k: Nat, rate: F32, +d: Nat, +xs: List<&2, Example>) -> Ctx:
  +n = List.length(&2, Example, xs)
  +x = Ex.xs(xs)
  Ctx{rate, (1.0 / F32.from_nat(n) : F32), T.RowTree.of(Fwd.depth(4n, n), x),
    T.Rows.transpose(d, x), OneHot.rows(k, Ex.ys(xs))}

# Zero weights for d features and k classes.
def Fit.zero(+k: Nat, +d: Nat) -> Wts:
  Wts{T.Rows.of(k, d, List.replicate(F32, Nat.mul(k, d), 0.0)),
    List.replicate(F32, k, 0.0)}

# Training from zero weights, on rows with d features and k classes.
def Fit.train(+k: Nat, steps: Nat, rate: F32, +d: Nat,
  +xs: List<&2, Example>) -> Fit:
  Fit.of(k, d, Train.run(steps, Fit.ctx(k, rate, d, xs), Fit.zero(k, d)))

def Fit.put(bad: Maybe<&2, Error>, +k: Nat, steps: Nat, rate: F32, +d: Nat,
  +xs: List<&2, Example>) -> Try(Fit):
  match bad:
    case Some{e}:
      Fail{e}
    case None{}:
      Done{Fit.train(k, steps, rate, d, xs)}

def Fit.go(xs: List<&2, Example>, +k: Nat, steps: Nat, rate: F32) -> Try(Fit):
  match xs:
    case Nil{}:
      Fail{NoRows{}}
    case +h <> +t:
      +d = List.length(&2, F32, Ex.x(h))
      Fit.put(Data.check(h <> t, d, k, 0n), k, steps, rate, d, h <> t)

# A model trained by gradient descent from zero weights. Each row must
# have the features of the first row, and a class less than the count of
# classes.
def Model.fit(cfg: Config, xs: List<&2, Example>) -> Try(Fit):
  match cfg:
    case Config{classes, steps, rate}:
      Fit.go(xs, classes, steps, rate)

def Model.w(m: Model) -> T.Tensor:
  match m:
    case Model{w, b}:
      w

def Model.b(m: Model) -> T.Tensor:
  match m:
    case Model{w, b}:
      b

def Model.scores.go(w: T.Tensor, b: T.Tensor, x: T.Tensor) -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    wt : T.Tensor <- T.Tensor.transpose(w)
    s : T.Tensor <- T.Tensor.matmul(x, wt)
    T.Tensor.add_row(s, b)

# The score of each class for each row of x: x w^T + b.
def Model.scores(m: Model, x: T.Tensor) -> Try(T.Tensor):
  match m:
    case Model{w, b}:
      Try.tensor(T.Tensor, Model.scores.go(w, b, x))

def Model.rows(m: Model, x: T.Tensor) -> Try(Mat()):
  do Try<Mat()>:
    s : T.Tensor <- Model.scores(m, x)
    Try.tensor(Mat(), T.Tensor.rows(s))

# The probability of each class for each row of x.
def Model.probs(m: Model, x: T.Tensor) -> Try(T.Tensor):
  do Try<T.Tensor>:
    rows : Mat() <- Model.rows(m, x)
    Try.tensor(T.Tensor, T.Tensor.matrix(Rows.softmax(rows)))

# The class of each row of x: the class with the largest score.
def Model.predict(m: Model, x: T.Tensor) -> Try(List<&2, U32>):
  do Try<List<&2, U32>>:
    rows : Mat() <- Model.rows(m, x)
    return Rows.argmax(rows)

# The count of places where two lists of classes are equal.
def Acc.hits(xs: List<&2, U32>, ys: List<&2, U32>, n: Nat) -> Nat:
  match xs ys:
    case x <> xt y <> yt:
      Acc.hits(xt, yt, Nat.add(n, Bool.pick(Nat, U32.is_eq(x, y), 1n, 0n)))
    case _ _:
      n

def Acc.of(+ps: List<&2, U32>, ys: List<&2, U32>) -> F32:
  (F32.from_nat(Acc.hits(ps, ys, 0n)) / F32.from_nat(List.length(&2, U32, ps)) : F32)

def Model.features(xs: List<&2, Example>) -> Try(T.Tensor):
  match xs:
    case Nil{}:
      Fail{NoRows{}}
    case h <> t:
      Try.tensor(T.Tensor, T.Tensor.matrix(Ex.xs(h <> t)))

# The part of the examples that the model puts in their true class.
def Model.accuracy(m: Model, +xs: List<&2, Example>) -> Try(F32):
  do Try<F32>:
    x : T.Tensor <- Model.features(xs)
    ps : List<&2, U32> <- Model.predict(m, x)
    return Acc.of(ps, Ex.ys(xs))

# The mean loss of the model on the examples: minus the mean log of the
# probability of the true class.
def Model.loss(m: Model, +xs: List<&2, Example>) -> Try(F32):
  do Try<F32>:
    x : T.Tensor <- Model.features(xs)
    +rows : Mat() <- Model.rows(m, x)
    +k : Nat = T.Rows.width(rows)
    return (Loss.sum(Rows.softmax(rows), OneHot.rows(k, Ex.ys(xs)), 0.0) /
      F32.from_nat(List.length(&2, Example, xs)) : F32)

# Text
# ----

def Error.show(e: Error) -> String:
  match e:
    case NoRows{}:
      "there are no rows"
    case Shape{message}:
      message
    case Table{message}:
      message
    case Labels{rows, labels}:
      "there are " ++ Nat.show(rows) ++ " rows, but " ++ Nat.show(labels) ++
        " classes"
    case Width{row, want, got}:
      "row " ++ Nat.show(row) ++ " has " ++ Nat.show(got) ++
        " features, but the first row has " ++ Nat.show(want)
    case Class{row, label, classes}:
      "row " ++ Nat.show(row) ++ " has the class " ++ U32.show(label) ++
        ", but there are " ++ Nat.show(classes) ++ " classes"

def Model.show(m: Model) -> String:
  match m:
    case Model{w, b}:
      "weights " ++ T.Tensor.show(w) ++ "\nbiases " ++ T.Tensor.show(b)
