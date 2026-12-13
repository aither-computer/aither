# learn

A softmax classifier, trained by gradient descent. The gradient of the
loss is written by hand. The classifier imports Base and `tensor`.
For CSV training data, use `Frame.load` from `frame/file.bend` and
the adapters `Try.frame` and `Data.frame` from `frame/learn.bend`.

```python
import Base
import ./frame/frame.bend as F
import ./frame/file.bend as Files
import ./frame/learn.bend as Adapt
import ./learn/learn.bend as L

def last(xs: List<&2, F32>, x: F32) -> F32:
  match xs:
    case Nil{}:
      x
    case h <> t:
      last(t, h)

def train(r: F.Try(F.Frame)) -> L.Try(String):
  do L.Try<String>:
    +f : F.Frame <- Adapt.Try.frame(F.Frame, r)
    xs : List<&2, L.Example> <- Adapt.Data.frame(f, "target")
    +s : L.Split = L.Split.of(xs, 30n, 7)
    +fit : L.Fit <- L.Model.fit(L.Config{3n, 500n, 0.1}, L.Split.train(s))
    acc : F32 <- L.Model.accuracy(L.Fit.model(fit), L.Split.test(s))
    return "last loss " ++ F32.show(last(L.Fit.losses(fit), 0.0)) ++
      "\ntest accuracy " ++ F32.show(acc)

def text(r: L.Try(String)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ L.Error.show(e)
    case Done{s}:
      s

def main() -> IO(Unit):
  do IO<Unit>:
    r : F.Try(F.Frame) <- Files.Frame.load("examples/iris.csv")
    IO.print(text(train(r)))
```

```text
last loss 0.18301548
test accuracy 1
```

Run it from the root of the repository: it reads `examples/iris.csv`.

## The model

- An `Example` is one row of features (`List<&2, F32>`) and its class, a
  `U32` from 0.
- A `Model` has a weight matrix `w` with one row for each class (shape
  `[k, d]`) and a bias vector `b` (shape `[k]`). The score of the classes
  for a row `x` is `x w^T + b`. The softmax of the scores gives the
  probabilities.
- The loss is the cross-entropy: minus the mean log of the probability of
  the true class. Its gradient by the scores is `(p - y) / n`, with `y` the
  one-hot class. The gradient by `w` is `(p - y)^T x / n`, by `b` the sum of
  `(p - y) / n` over the rows.
- `Model.fit` starts from zero weights and makes `steps` steps of gradient
  descent on all rows. It records the loss of each step, before the update
  of the step.
- `Split.of(xs, n, seed)` puts the examples in a random order and gives the
  first `n` to the test set and the others to the training set. The order
  comes from a linear congruential generator: the same seed gives the same
  order, so the same seed gives the same weights.
- `Try(A)` is the result of an operation that can fail. It is a monad, as
  in `tensor` and `frame`. `Try.tensor` and `Adapt.Try.frame` change the results
  of those packages into results of this package.

## The defs

| Def | Result |
| --- | --- |
| `Data.of(x, y)` | The examples of a matrix of features and a list of classes. |
| `Adapt.Data.frame(f, target)` | The examples of a frame: the number columns, and the class numbers of the text column `target`. |
| `Shuffle.of(xs, seed)` | The examples in a random order. |
| `Split.of(xs, n, seed)` | `n` test examples and the other training examples. `Split.train`, `Split.test`. |
| `Model.fit(Config{classes, steps, rate}, xs)` | A `Fit`: the model (`Fit.model`) and the loss of each step (`Fit.losses`). |
| `Model.scores(m, x)` | The score of each class for each row: a matrix `[n, k]`. |
| `Model.probs(m, x)` | The probability of each class for each row. |
| `Model.predict(m, x)` | The class with the largest score, for each row. |
| `Model.accuracy(m, xs)` | The part of the examples that the model puts in their class. |
| `Model.loss(m, xs)` | The mean cross-entropy on the examples. |
| `Vec.softmax`, `Vec.argmax`, `OneHot.of` | The parts, on one row. |
| `Model.show`, `Error.show` | Text. |

`Model.fit` refuses an empty list, a row with a count of features that
differs from the first row, and a class that is not less than `classes`.

## Laws and checks

```bash
bend learn/PROOF.bend    # the laws: must print ALL PROOFS CHECK
bend learn/check.bend    # the values: each line must start with ok
bend frame/check.bend    # includes training on the Iris CSV
```

Run the commands from the root of the repository.

- `shuffle_count`: a shuffle keeps the count of examples.
- `split_whole`: the test set, then the training set, are all the shuffled
  examples.
- `fwd_par_is_seq`: the forward pass in parallel is the forward pass in
  sequence, for each depth of the division.
- `train_losses`, `fit_losses`: a run records one loss for each step.
- `fit_weights_valid`, `fit_biases_valid`: training keeps the shape of the
  model. The weights of a fit have k rows of d numbers and its biases have
  k numbers, so both tensors are valid for any examples and any count of
  steps.
- `softmax_count`, `onehot_count`, `predict_count`: the counts of the
  parts.

`learn/check.bend` compares the softmax, one step of gradient descent and its
loss with values computed by hand. `frame/check.bend` runs the Iris checks
on the examples from `examples/iris.csv`. The loss of the
last step is less than the loss of the first step, the accuracy on 30 test
rows is above 0.9, and the same seed gives the same weights.

## Speed

```bash
bend learn/bench/train.bend -o train
./train 10000 1000 --threads 4       # a fit: 10,000 rows, 1000 steps
./train 10000 100 fwd --threads 4    # only the forward pass, 100 times
```

The forward pass works on a tree of blocks of rows, as the product of
`tensor` (`tensor/bench/README.md`). `Fit.ctx` makes the tree once for all
the steps, and each block works on its own copy of the weights and the
biases. A row of this model is little work (12 products and a softmax of
3), so a block keeps 1024 rows or more (`Fwd.depth`): with blocks of 40
rows, the forks cost more than they gain.

Measured on 2026-12-10 with bend 2.0.37 on an Apple M4 (4 performance and
6 efficiency cores), on 10,000 rows of 4 features and 3 classes. Other
work took about one core during the runs. Times in ms.

100 steps, the median of five runs:

| Threads | Before | Tree |
| ------- | ------ | ---- |
| 1       | 930    | 774  |
| 4       | 936    | 635  |
| 10      | 961    | 574  |

1000 steps, the median of three runs, old and new in turn:

| Threads | Before | Tree  |
| ------- | ------ | ----- |
| 1       | 12898  | 10003 |
| 4       | 12827  | 11328 |
| 10      | 13990  | 10632 |

"Before" is the first `Fwd.par`: a fork whose arguments are calls
(`List.take`, `List.drop`), 256 blocks, and the rows cut again at each
step. It does not spread over the cores.

Two things keep the gain small:

1. **The rest of a step is sequential.** The forward pass is about a
   third of a step (296 of 790 ms at 100 steps on one core). The gradient (`Grad.diff`, `T.Rows.transpose`,
   `T.Mat.seq(g, xc)`), the loss and the sums run on one core.
2. **A long run slows down.** The time of a step grows during a run (at
   10 threads: 6.3 ms for each of the first 100 steps, 13.9 ms for each of
   1000), while the memory stays at 14 MB. This is bendlang/bend#1007:
   identical work in one process slows down, more so with threads. In
   1000 steps it takes the gain of the threads away.

## Limits

- One layer, with no automatic differentiation.
- The data is a linked list, as in `tensor`. The shuffle is an insertion
  sort, with a time in proportion to the square of the count of rows.
- Only the forward pass runs on many cores (see "Speed").
- The training uses all rows at each step. There are no batches, no
  regularization and no scaling of the features.
- The class names of a frame are not a part of the model. Keep the
  `F.Codes` of the target column to name the classes.
