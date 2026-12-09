# The proofs of the laws in LAWS.bend. Run: bend learn/PROOF.bend

import Base
import ../tensor/tensor.bend as T
import ./learn.bend as L
import ./LAWS.bend as Laws

# Shuffle and split
# -----------------

law keys_count:
  for xs: List<&2, L.Example>
  for s: U32
  {List.length(&2, L.Keyed, L.Shuffle.keys(xs, s)) == List.length(&2, L.Example, xs) : Nat}

def keys_count(xs, s):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %keys_count(t, L.Rng.next(s)) : {1n+List.length(&2, L.Keyed, L.Shuffle.keys(t, L.Rng.next(s))) == 1n+_ : Nat}
      {==}

# Sort.insert does not look at rest when c is True. When c is False, rest
# is k inserted in t.
law put_count:
  for c: Bool
  for k: L.Keyed
  for h: L.Keyed
  for +t: List<&2, L.Keyed>
  for +rest: List<&2, L.Keyed>
  for e: {List.length(&2, L.Keyed, rest) == 1n+List.length(&2, L.Keyed, t) : Nat}
  {List.length(&2, L.Keyed, L.Sort.put(c, k, h, t, rest)) == 1n+1n+List.length(&2, L.Keyed, t) : Nat}

def put_count(c, k, h, t, rest, e):
  match c:
    case True{}:
      {==}
    case False{}:
      %e : {1n+List.length(&2, L.Keyed, rest) == 1n+_ : Nat}
      {==}

law insert_count:
  for +k: L.Keyed
  for xs: List<&2, L.Keyed>
  {List.length(&2, L.Keyed, L.Sort.insert(k, xs)) == 1n+List.length(&2, L.Keyed, xs) : Nat}

def insert_count(k, xs):
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      put_count(U32.is_le(L.Keyed.key(k), L.Keyed.key(h)), k, h, t, L.Sort.insert(k, t), insert_count(k, t))

law sort_count:
  for xs: List<&2, L.Keyed>
  {List.length(&2, L.Keyed, L.Sort.all(xs)) == List.length(&2, L.Keyed, xs) : Nat}

def sort_count(xs):
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      %sort_count(t) : {List.length(&2, L.Keyed, L.Sort.insert(h, L.Sort.all(t))) == 1n+_ : Nat}
      insert_count(h, L.Sort.all(t))

law strip_count:
  for xs: List<&2, L.Keyed>
  {List.length(&2, L.Example, L.Shuffle.strip(xs)) == List.length(&2, L.Keyed, xs) : Nat}

def strip_count(xs):
  match xs:
    case Nil{}:
      {==}
    case L.Keyed{k, e} <> t:
      %strip_count(t) : {1n+List.length(&2, L.Example, L.Shuffle.strip(t)) == 1n+_ : Nat}
      {==}

def Laws.shuffle_count(xs, seed):
  Equal.trans(Nat,
    List.length(&2, L.Example, L.Shuffle.strip(L.Sort.all(L.Shuffle.keys(xs, seed)))),
    List.length(&2, L.Keyed, L.Sort.all(L.Shuffle.keys(xs, seed))),
    List.length(&2, L.Example, xs),
    strip_count(L.Sort.all(L.Shuffle.keys(xs, seed))),
    Equal.trans(Nat,
      List.length(&2, L.Keyed, L.Sort.all(L.Shuffle.keys(xs, seed))),
      List.length(&2, L.Keyed, L.Shuffle.keys(xs, seed)),
      List.length(&2, L.Example, xs),
      sort_count(L.Shuffle.keys(xs, seed)),
      keys_count(xs, seed)))

# The first n examples, then the examples after them, are all the examples.
law take_drop:
  for +xs: List<&2, L.Example>
  for +n: Nat
  {List.append(&2, L.Example, List.take(&2, L.Example, xs, n), List.drop(&2, L.Example, xs, n)) == xs : List<&2, L.Example>}

def take_drop(xs, n):
  match xs n:
    case Nil{} _:
      {==}
    case h <> t 0n:
      {==}
    case h <> t 1n+p:
      %take_drop(t, p) : {h <> List.append(&2, L.Example, List.take(&2, L.Example, t, p), List.drop(&2, L.Example, t, p)) == h <> _ : List<&2, L.Example>}
      {==}

def Laws.split_whole(xs, n, seed):
  take_drop(L.Shuffle.of(xs, seed), n)

# Rows
# ----

law exps_count:
  for xs: List<&2, F32>
  for +m: F32
  {List.length(&2, F32, L.Vec.exps(xs, m)) == List.length(&2, F32, xs) : Nat}

def exps_count(xs, m):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %exps_count(t, m) : {1n+List.length(&2, F32, L.Vec.exps(t, m)) == 1n+_ : Nat}
      {==}

law scale_count:
  for xs: List<&2, F32>
  for +k: F32
  {List.length(&2, F32, T.Vec.scale(xs, k)) == List.length(&2, F32, xs) : Nat}

def scale_count(xs, k):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %scale_count(t, k) : {1n+List.length(&2, F32, T.Vec.scale(t, k)) == 1n+_ : Nat}
      {==}

def Laws.softmax_count(xs):
  Equal.trans(Nat,
    List.length(&2, F32, T.Vec.scale(L.Vec.exps(xs, L.Vec.max(xs, T.Rows.head(xs))), F32.div(1.0, T.Vec.sum(L.Vec.exps(xs, L.Vec.max(xs, T.Rows.head(xs))), 0.0)))),
    List.length(&2, F32, L.Vec.exps(xs, L.Vec.max(xs, T.Rows.head(xs)))),
    List.length(&2, F32, xs),
    scale_count(L.Vec.exps(xs, L.Vec.max(xs, T.Rows.head(xs))), F32.div(1.0, T.Vec.sum(L.Vec.exps(xs, L.Vec.max(xs, T.Rows.head(xs))), 0.0))),
    exps_count(xs, L.Vec.max(xs, T.Rows.head(xs))))

law onehot_go:
  for k: Nat
  for +c: U32
  for +y: U32
  {List.length(&2, F32, L.OneHot.go(k, c, y)) == k : Nat}

def onehot_go(k, c, y):
  match k:
    case 0n:
      {==}
    case 1n+p:
      %onehot_go(p, (c + 1 : U32), y) : {1n+List.length(&2, F32, L.OneHot.go(p, (c + 1 : U32), y)) == 1n+_ : Nat}
      {==}

def Laws.onehot_count(k, y):
  onehot_go(k, 0, y)

def Laws.predict_count(rows):
  match rows:
    case Nil{}:
      {==}
    case h <> t:
      %Laws.predict_count(t) : {1n+List.length(&2, U32, L.Rows.argmax(t)) == 1n+_ : Nat}
      {==}

# The forward pass
# ----------------

law rows_take_drop:
  for +xs: List<&2, List<&2, F32>>
  for +n: Nat
  {List.append(&2, List<&2, F32>, List.take(&2, List<&2, F32>, xs, n), List.drop(&2, List<&2, F32>, xs, n)) == xs : List<&2, List<&2, F32>>}

def rows_take_drop(xs, n):
  match xs n:
    case Nil{} _:
      {==}
    case h <> t 0n:
      {==}
    case h <> t 1n+p:
      %rows_take_drop(t, p) : {h <> List.append(&2, List<&2, F32>, List.take(&2, List<&2, F32>, t, p), List.drop(&2, List<&2, F32>, t, p)) == h <> _ : List<&2, List<&2, F32>>}
      {==}

# The forward pass of two parts of the rows, joined, is the forward pass
# of the joined rows.
law seq_split:
  for +xs: List<&2, List<&2, F32>>
  for +ys: List<&2, List<&2, F32>>
  for +w: List<&2, List<&2, F32>>
  for +b: List<&2, F32>
  {List.append(&2, List<&2, F32>, L.Fwd.seq(xs, w, b), L.Fwd.seq(ys, w, b)) == L.Fwd.seq(List.append(&2, List<&2, F32>, xs, ys), w, b) : List<&2, List<&2, F32>>}

def seq_split(xs, ys, w, b):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %seq_split(t, ys, w, b) : {L.Fwd.row(w, b, h) <> List.append(&2, List<&2, F32>, L.Fwd.seq(t, w, b), L.Fwd.seq(ys, w, b)) == L.Fwd.row(w, b, h) <> _ : List<&2, List<&2, F32>>}
      {==}

# The half of the rows where Fwd.par divides them.
def half(rows: List<&2, List<&2, F32>>) -> Nat:
  Nat.div(List.length(&2, List<&2, F32>, rows), 2n)

def Laws.fwd_par_is_seq(depth, rows, w, b):
  match depth:
    case 0n:
      {==}
    case 1n+p:
      %rows_take_drop(rows, half(rows)) : {List.append(&2, List<&2, F32>, L.Fwd.par(p, List.take(&2, List<&2, F32>, rows, half(rows)), w, b), L.Fwd.par(p, List.drop(&2, List<&2, F32>, rows, half(rows)), w, b)) == L.Fwd.seq(_, w, b) : List<&2, List<&2, F32>>}
      %seq_split(List.take(&2, List<&2, F32>, rows, half(rows)), List.drop(&2, List<&2, F32>, rows, half(rows)), w, b) : {List.append(&2, List<&2, F32>, L.Fwd.par(p, List.take(&2, List<&2, F32>, rows, half(rows)), w, b), L.Fwd.par(p, List.drop(&2, List<&2, F32>, rows, half(rows)), w, b)) == _ : List<&2, List<&2, F32>>}
      %Laws.fwd_par_is_seq(p, List.take(&2, List<&2, F32>, rows, half(rows)), w, b) : {List.append(&2, List<&2, F32>, L.Fwd.par(p, List.take(&2, List<&2, F32>, rows, half(rows)), w, b), L.Fwd.par(p, List.drop(&2, List<&2, F32>, rows, half(rows)), w, b)) == List.append(&2, List<&2, F32>, _, L.Fwd.seq(List.drop(&2, List<&2, F32>, rows, half(rows)), w, b)) : List<&2, List<&2, F32>>}
      %Laws.fwd_par_is_seq(p, List.drop(&2, List<&2, F32>, rows, half(rows)), w, b) : {List.append(&2, List<&2, F32>, L.Fwd.par(p, List.take(&2, List<&2, F32>, rows, half(rows)), w, b), L.Fwd.par(p, List.drop(&2, List<&2, F32>, rows, half(rows)), w, b)) == List.append(&2, List<&2, F32>, L.Fwd.par(p, List.take(&2, List<&2, F32>, rows, half(rows)), w, b), _) : List<&2, List<&2, F32>>}
      {==}

# Training
# --------

law push_losses:
  for +loss: F32
  for r: L.Run
  {loss <> L.Run.losses(r) == L.Run.losses(L.Run.push(loss, r)) : List<&2, F32>}

def push_losses(loss, r):
  match r:
    case L.Run{wts, losses}:
      {==}

def Laws.train_losses(steps, ctx, wts):
  match steps:
    case 0n:
      {==}
    case 1n+p:
      %push_losses(L.Step.loss(L.Train.step(ctx, wts)), L.Train.run(p, ctx, L.Step.next(L.Train.step(ctx, wts)))) : {List.length(&2, F32, _) == 1n+p : Nat}
      %Laws.train_losses(p, ctx, L.Step.next(L.Train.step(ctx, wts))) : {1n+List.length(&2, F32, L.Run.losses(L.Train.run(p, ctx, L.Step.next(L.Train.step(ctx, wts))))) == 1n+_ : Nat}
      {==}

law of_losses:
  for +k: Nat
  for +d: Nat
  for r: L.Run
  {L.Run.losses(r) == L.Fit.losses(L.Fit.of(k, d, r)) : List<&2, F32>}

def of_losses(k, d, r):
  match r:
    case L.Run{L.Wts{w, b}, losses}:
      {==}

def Laws.fit_losses(k, steps, rate, d, xs):
  %of_losses(k, d, L.Train.run(steps, L.Fit.ctx(k, rate, d, xs), L.Fit.zero(k, d))) : {List.length(&2, F32, _) == steps : Nat}
  Laws.train_losses(steps, L.Fit.ctx(k, rate, d, xs), L.Fit.zero(k, d))
