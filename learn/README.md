# learn

A softmax classifier, trained by gradient descent. The gradient of the
loss is written by hand. The package imports Base, `tensor` and `frame`.

```python
import Base
import ./frame/frame.bend as F
import ./learn/learn.bend as L

def last(xs: List<&2, F32>, x: F32) -> F32:
  match xs:
    case Nil{}:
      x
    case h <> t:
      last(t, h)

def train(r: F.Try(F.Frame)) -> L.Try(String):
  do L.Try<String>:
    +f : F.Frame <- L.Try.frame(F.Frame, r)
    xs : List<&2, L.Example> <- L.Data.frame(f, "target")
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
    r : F.Try(F.Frame) <- F.Frame.load("examples/iris.csv")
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
  in `tensor` and `frame`. `Try.tensor` and `Try.frame` change the results
  of those packages into results of this package.

## The defs

| Def | Result |
| --- | --- |
| `Data.of(x, y)` | The examples of a matrix of features and a list of classes. |
| `Data.frame(f, target)` | The examples of a frame: the number columns, and the class numbers of the text column `target`. |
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
```

Run `check.bend` from the root of the repository: it trains on
`examples/iris.csv`.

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

`check.bend` compares the softmax, one step of gradient descent and its
loss with values computed by hand, and trains on Iris: the loss of the
last step is less than the loss of the first step, the accuracy on 30 test
rows is above 0.9, and the same seed gives the same weights.

## Limits

- One layer, with no automatic differentiation.
- The data is a linked list, as in `tensor`. The shuffle is an insertion
  sort, with a time in proportion to the square of the count of rows.
- The training uses all rows at each step. There are no batches, no
  regularization and no scaling of the features.
- The class names of a frame are not a part of the model. Keep the
  `F.Codes` of the target column to name the classes.
