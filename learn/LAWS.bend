# The laws of the learn package. bend learn/PROOF.bend checks that each
# one holds.
#
# The checker does not compute F32 arithmetic, so these laws are about the
# structure of the results: counts, the split and the parallel forward
# pass. The values are checked at run time in check.bend.

import Base
import ../tensor/tensor.bend as T
import ./learn.bend as L

# Shuffle and split
# -----------------

# A shuffle keeps the count of examples.
law shuffle_count:
  for +xs: List<&2, L.Example>
  for +seed: U32
  {List.length(&2, L.Example, L.Shuffle.of(xs, seed)) == List.length(&2, L.Example, xs) : Nat}

# The test set, then the training set, are all the shuffled examples:
# each example is in one of the two sets, one time.
law split_whole:
  for +xs: List<&2, L.Example>
  for +n: Nat
  for +seed: U32
  {List.append(&2, L.Example, L.Split.test(L.Split.of(xs, n, seed)), L.Split.train(L.Split.of(xs, n, seed))) == L.Shuffle.of(xs, seed) : List<&2, L.Example>}

# Rows
# ----

# The softmax gives one probability for each number.
law softmax_count:
  for +xs: List<&2, F32>
  {List.length(&2, F32, L.Vec.softmax(xs)) == List.length(&2, F32, xs) : Nat}

# A one-hot class for k classes has k numbers.
law onehot_count:
  for k: Nat
  for y: U32
  {List.length(&2, F32, L.OneHot.of(k, y)) == k : Nat}

# There is one predicted class for each row of scores.
law predict_count:
  for rows: List<&2, List<&2, F32>>
  {List.length(&2, U32, L.Rows.argmax(rows)) == List.length(&2, List<&2, F32>, rows) : Nat}

# Training
# --------

# The forward pass that runs in parallel is the forward pass that runs in
# sequence, for each depth of the division.
law fwd_par_is_seq:
  for +depth: Nat
  for +rows: List<&2, List<&2, F32>>
  for +w: List<&2, List<&2, F32>>
  for +b: List<&2, F32>
  {L.Fwd.par(depth, rows, w, b) == L.Fwd.seq(rows, w, b) : List<&2, List<&2, F32>>}

# A run records one loss for each step.
law train_losses:
  for +steps: Nat
  for +ctx: L.Ctx
  for +wts: L.Wts
  {List.length(&2, F32, L.Run.losses(L.Train.run(steps, ctx, wts))) == steps : Nat}

# A fit records one loss for each step of its configuration.
law fit_losses:
  for +k: Nat
  for +steps: Nat
  for +rate: F32
  for +d: Nat
  for +xs: List<&2, L.Example>
  {List.length(&2, F32, L.Fit.losses(L.Fit.train(k, steps, rate, d, xs))) == steps : Nat}

# Training keeps the shape of the model: the weights of a fit have k rows
# of d numbers, and its biases have k numbers, for any examples.
law fit_weights_valid:
  for +k: Nat
  for +steps: Nat
  for +rate: F32
  for +d: Nat
  for +xs: List<&2, L.Example>
  {T.Tensor.valid(L.Model.w(L.Fit.model(L.Fit.train(k, steps, rate, d, xs)))) == True{} : Bool}

law fit_biases_valid:
  for +k: Nat
  for +steps: Nat
  for +rate: F32
  for +d: Nat
  for +xs: List<&2, L.Example>
  {T.Tensor.valid(L.Model.b(L.Fit.model(L.Fit.train(k, steps, rate, d, xs)))) == True{} : Bool}
