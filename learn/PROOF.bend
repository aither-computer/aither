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

# The shape of the model
# ----------------------
#
# The invariant of a run: the weights have one row for each bias, and each
# row has one number for each column of features (Ctx.xc). A step keeps
# the count of biases and the invariant, for any examples: the gradient has
# one row for each bias, and Rows.transpose gives xc one row for each
# feature.

# The length of each row.
def lens(rows: List<&2, List<&2, F32>>) -> List<&2, Nat>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      List.length(&2, F32, h) <> lens(t)

def nat_sum(ns: List<&2, Nat>) -> Nat:
  match ns:
    case Nil{}:
      0n
    case h <> t:
      Nat.add(h, nat_sum(t))

# The smaller number of each pair, to the end of the shorter list.
def mins(a: List<&2, Nat>, b: List<&2, Nat>) -> List<&2, Nat>:
  match a b:
    case x <> xt y <> yt:
      Nat.min(x, y) <> mins(xt, yt)
    case _ _:
      Nil{}

def wts_w(t: L.Wts) -> List<&2, List<&2, F32>>:
  match t:
    case L.Wts{w, b}:
      w

def wts_b(t: L.Wts) -> List<&2, F32>:
  match t:
    case L.Wts{w, b}:
      b

def ctx_xc(c: L.Ctx) -> List<&2, List<&2, F32>>:
  match c:
    case L.Ctx{rate, scale, depth, x, xc, y}:
      xc

def run_wts(r: L.Run) -> L.Wts:
  match r:
    case L.Run{wts, losses}:
      wts

def next(ctx: L.Ctx, wts: L.Wts) -> L.Wts:
  L.Step.next(L.Train.step(ctx, wts))

law is_eq_refl:
  for n: Nat
  {Nat.is_eq(n, n) == True{} : Bool}

def is_eq_refl(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      is_eq_refl(p)

law replicate_length:
  for +n: Nat
  for +v: F32
  {n == List.length(&2, F32, List.replicate(F32, n, v)) : Nat}

def replicate_length(n, v):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %replicate_length(p, v) : {1n+p == 1n+_ : Nat}
      {==}

law mul_one:
  for n: Nat
  {n == Nat.mul(n, 1n) : Nat}

def mul_one(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %mul_one(p) : {1n+p == 1n+_ : Nat}
      {==}

law min_same:
  for +n: Nat
  {n == Nat.min(n, n) : Nat}

def min_same(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %min_same(p) : {1n+p == 1n+_ : Nat}
      {==}

law mins_same:
  for +n: Nat
  for +m: Nat
  {List.replicate(Nat, n, m) == mins(List.replicate(Nat, n, m), List.replicate(Nat, n, m)) : List<&2, Nat>}

def mins_same(n, m):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %mins_same(p, m) : {m <> List.replicate(Nat, p, m) == Nat.min(m, m) <> _ : List<&2, Nat>}
      %min_same(m) : {m <> List.replicate(Nat, p, m) == _ <> List.replicate(Nat, p, m) : List<&2, Nat>}
      {==}

# Lengths of the parts of a step

law zip_sub_len:
  for +xs: List<&2, F32>
  for +ys: List<&2, F32>
  {Nat.min(List.length(&2, F32, xs), List.length(&2, F32, ys)) == List.length(&2, F32, T.Vec.zip(~F32.sub, xs, ys)) : Nat}

def zip_sub_len(xs, ys):
  match xs ys:
    case Nil{} _:
      {==}
    case x <> xt Nil{}:
      {==}
    case x <> xt y <> yt:
      %zip_sub_len(xt, yt) : {1n+Nat.min(List.length(&2, F32, xt), List.length(&2, F32, yt)) == 1n+_ : Nat}
      {==}

law upd_vec_len:
  for +w: List<&2, F32>
  for +g: List<&2, F32>
  for +rate: F32
  {Nat.min(List.length(&2, F32, w), List.length(&2, F32, g)) == List.length(&2, F32, L.Upd.vec(w, g, rate)) : Nat}

def upd_vec_len(w, g, rate):
  %zip_sub_len(w, T.Vec.scale(g, rate)) : {Nat.min(List.length(&2, F32, w), List.length(&2, F32, g)) == _ : Nat}
  %scale_count(g, rate) : {Nat.min(List.length(&2, F32, w), _) == Nat.min(List.length(&2, F32, w), List.length(&2, F32, T.Vec.scale(g, rate))) : Nat}
  {==}

law upd_rows_lens:
  for +ws: List<&2, List<&2, F32>>
  for +gs: List<&2, List<&2, F32>>
  for +rate: F32
  {mins(lens(ws), lens(gs)) == lens(L.Upd.rows(ws, gs, rate)) : List<&2, Nat>}

def upd_rows_lens(ws, gs, rate):
  match ws gs:
    case Nil{} _:
      {==}
    case w <> wt Nil{}:
      {==}
    case w <> wt g <> gt:
      %upd_rows_lens(wt, gt, rate) : {Nat.min(List.length(&2, F32, w), List.length(&2, F32, g)) <> mins(lens(wt), lens(gt)) == List.length(&2, F32, L.Upd.vec(w, g, rate)) <> _ : List<&2, Nat>}
      %upd_vec_len(w, g, rate) : {Nat.min(List.length(&2, F32, w), List.length(&2, F32, g)) <> mins(lens(wt), lens(gt)) == _ <> mins(lens(wt), lens(gt)) : List<&2, Nat>}
      {==}

law row_count:
  for +row: List<&2, F32>
  for cols: List<&2, List<&2, F32>>
  {List.length(&2, List<&2, F32>, cols) == List.length(&2, F32, T.Mat.row(row, cols)) : Nat}

def row_count(row, cols):
  match cols:
    case Nil{}:
      {==}
    case c <> t:
      %row_count(row, t) : {1n+List.length(&2, List<&2, F32>, t) == 1n+_ : Nat}
      {==}

law seq_lens:
  for rows: List<&2, List<&2, F32>>
  for +cols: List<&2, List<&2, F32>>
  {List.replicate(Nat, List.length(&2, List<&2, F32>, rows), List.length(&2, List<&2, F32>, cols)) == lens(T.Mat.seq(rows, cols)) : List<&2, Nat>}

def seq_lens(rows, cols):
  match rows:
    case Nil{}:
      {==}
    case r <> t:
      %seq_lens(t, cols) : {List.length(&2, List<&2, F32>, cols) <> List.replicate(Nat, List.length(&2, List<&2, F32>, t), List.length(&2, List<&2, F32>, cols)) == List.length(&2, F32, T.Mat.row(r, cols)) <> _ : List<&2, Nat>}
      %row_count(r, cols) : {List.length(&2, List<&2, F32>, cols) <> List.replicate(Nat, List.length(&2, List<&2, F32>, t), List.length(&2, List<&2, F32>, cols)) == _ <> List.replicate(Nat, List.length(&2, List<&2, F32>, t), List.length(&2, List<&2, F32>, cols)) : List<&2, Nat>}
      {==}

law transpose_count:
  for cols: Nat
  for +rows: List<&2, List<&2, F32>>
  {cols == List.length(&2, List<&2, F32>, T.Rows.transpose(cols, rows)) : Nat}

def transpose_count(cols, rows):
  match cols:
    case 0n:
      {==}
    case 1n+p:
      %transpose_count(p, T.Rows.tails(rows)) : {1n+p == 1n+_ : Nat}
      {==}

law sums_count:
  for g: List<&2, List<&2, F32>>
  {List.length(&2, List<&2, F32>, g) == List.length(&2, F32, L.Rows.sums(g)) : Nat}

def sums_count(g):
  match g:
    case Nil{}:
      {==}
    case h <> t:
      %sums_count(t) : {1n+List.length(&2, List<&2, F32>, t) == 1n+_ : Nat}
      {==}

# A step

# The biases after a step: one for each bias before it. dg: the gradient of
# the scores, one row for each example.
law vec_keep:
  for +b: List<&2, F32>
  for +dg: List<&2, List<&2, F32>>
  for +rate: F32
  {List.length(&2, F32, b) == List.length(&2, F32, L.Upd.vec(b, L.Rows.sums(T.Rows.transpose(List.length(&2, F32, b), dg)), rate)) : Nat}

def vec_keep(b, dg, rate):
  %upd_vec_len(b, L.Rows.sums(T.Rows.transpose(List.length(&2, F32, b), dg)), rate) : {List.length(&2, F32, b) == _ : Nat}
  %sums_count(T.Rows.transpose(List.length(&2, F32, b), dg)) : {List.length(&2, F32, b) == Nat.min(List.length(&2, F32, b), _) : Nat}
  %transpose_count(List.length(&2, F32, b), dg) : {List.length(&2, F32, b) == Nat.min(List.length(&2, F32, b), _) : Nat}
  min_same(List.length(&2, F32, b))

# The weights after a step, when the gradient g has n rows and xc has m.
law upd_w:
  for +w: List<&2, List<&2, F32>>
  for +g: List<&2, List<&2, F32>>
  for +xc: List<&2, List<&2, F32>>
  for +rate: F32
  for +n: Nat
  for +m: Nat
  for e: {List.replicate(Nat, n, m) == lens(w) : List<&2, Nat>}
  for eg: {n == List.length(&2, List<&2, F32>, g) : Nat}
  for ex: {m == List.length(&2, List<&2, F32>, xc) : Nat}
  {List.replicate(Nat, n, m) == lens(L.Upd.rows(w, T.Mat.seq(g, xc), rate)) : List<&2, Nat>}

def upd_w(w, g, xc, rate, n, m, e, eg, ex):
  %upd_rows_lens(w, T.Mat.seq(g, xc), rate) : {List.replicate(Nat, n, m) == _ : List<&2, Nat>}
  %e : {List.replicate(Nat, n, m) == mins(_, lens(T.Mat.seq(g, xc))) : List<&2, Nat>}
  %seq_lens(g, xc) : {List.replicate(Nat, n, m) == mins(List.replicate(Nat, n, m), _) : List<&2, Nat>}
  %eg : {List.replicate(Nat, n, m) == mins(List.replicate(Nat, n, m), List.replicate(Nat, _, List.length(&2, List<&2, F32>, xc))) : List<&2, Nat>}
  %ex : {List.replicate(Nat, n, m) == mins(List.replicate(Nat, n, m), List.replicate(Nat, n, _)) : List<&2, Nat>}
  mins_same(n, m)

law step_b:
  for +ctx: L.Ctx
  for +wts: L.Wts
  {List.length(&2, F32, wts_b(wts)) == List.length(&2, F32, wts_b(next(ctx, wts))) : Nat}

def step_b(ctx, wts):
  match ctx wts:
    case L.Ctx{rate, scale, depth, x, xc, y} L.Wts{w, b}:
      vec_keep(b, L.Grad.diff(L.Fwd.par(depth, x, w, b), y, scale), rate)

law step_w:
  for +ctx: L.Ctx
  for +wts: L.Wts
  for e: {List.replicate(Nat, List.length(&2, F32, wts_b(wts)), List.length(&2, List<&2, F32>, ctx_xc(ctx))) == lens(wts_w(wts)) : List<&2, Nat>}
  {List.replicate(Nat, List.length(&2, F32, wts_b(next(ctx, wts))), List.length(&2, List<&2, F32>, ctx_xc(ctx))) == lens(wts_w(next(ctx, wts))) : List<&2, Nat>}

def step_w(ctx, wts, e):
  match ctx wts:
    case L.Ctx{rate, scale, depth, x, xc, y} L.Wts{w, b}:
      %vec_keep(b, L.Grad.diff(L.Fwd.par(depth, x, w, b), y, scale), rate) : {List.replicate(Nat, _, List.length(&2, List<&2, F32>, xc)) == lens(L.Upd.rows(w, T.Mat.seq(T.Rows.transpose(List.length(&2, F32, b), L.Grad.diff(L.Fwd.par(depth, x, w, b), y, scale)), xc), rate)) : List<&2, Nat>}
      upd_w(w, T.Rows.transpose(List.length(&2, F32, b), L.Grad.diff(L.Fwd.par(depth, x, w, b), y, scale)), xc, rate, List.length(&2, F32, b), List.length(&2, List<&2, F32>, xc), e, transpose_count(List.length(&2, F32, b), L.Grad.diff(L.Fwd.par(depth, x, w, b), y, scale)), {==})

# A run

law push_wts:
  for +l: F32
  for r: L.Run
  {run_wts(r) == run_wts(L.Run.push(l, r)) : L.Wts}

def push_wts(l, r):
  match r:
    case L.Run{wts, losses}:
      {==}

law run_b:
  for +steps: Nat
  for +ctx: L.Ctx
  for +wts: L.Wts
  {List.length(&2, F32, wts_b(wts)) == List.length(&2, F32, wts_b(run_wts(L.Train.run(steps, ctx, wts)))) : Nat}

def run_b(steps, ctx, wts):
  match steps:
    case 0n:
      {==}
    case 1n+p:
      %push_wts(L.Step.loss(L.Train.step(ctx, wts)), L.Train.run(p, ctx, next(ctx, wts))) : {List.length(&2, F32, wts_b(wts)) == List.length(&2, F32, wts_b(_)) : Nat}
      Equal.trans(Nat, List.length(&2, F32, wts_b(wts)), List.length(&2, F32, wts_b(next(ctx, wts))), List.length(&2, F32, wts_b(run_wts(L.Train.run(p, ctx, next(ctx, wts))))), step_b(ctx, wts), run_b(p, ctx, next(ctx, wts)))

law run_w:
  for +steps: Nat
  for +ctx: L.Ctx
  for +wts: L.Wts
  for e: {List.replicate(Nat, List.length(&2, F32, wts_b(wts)), List.length(&2, List<&2, F32>, ctx_xc(ctx))) == lens(wts_w(wts)) : List<&2, Nat>}
  {List.replicate(Nat, List.length(&2, F32, wts_b(run_wts(L.Train.run(steps, ctx, wts)))), List.length(&2, List<&2, F32>, ctx_xc(ctx))) == lens(wts_w(run_wts(L.Train.run(steps, ctx, wts)))) : List<&2, Nat>}

def run_w(steps, ctx, wts, e):
  match steps:
    case 0n:
      e
    case 1n+p:
      %push_wts(L.Step.loss(L.Train.step(ctx, wts)), L.Train.run(p, ctx, next(ctx, wts))) : {List.replicate(Nat, List.length(&2, F32, wts_b(_)), List.length(&2, List<&2, F32>, ctx_xc(ctx))) == lens(wts_w(_)) : List<&2, Nat>}
      run_w(p, ctx, next(ctx, wts), step_w(ctx, wts, e))

# The zero weights of a fit

law take_rep:
  for d: Nat
  for +m: Nat
  for +x: F32
  {d == List.length(&2, F32, List.take(&2, F32, List.replicate(F32, Nat.add(d, m), x), d)) : Nat}

def take_rep(d, m, x):
  match d m:
    case 0n 0n:
      {==}
    case 0n 1n+q:
      {==}
    case 1n+p _:
      %take_rep(p, m, x) : {1n+p == 1n+_ : Nat}
      {==}

law drop_rep:
  for +d: Nat
  for +m: Nat
  for +x: F32
  {List.replicate(F32, m, x) == List.drop(&2, F32, List.replicate(F32, Nat.add(d, m), x), d) : List<&2, F32>}

def drop_rep(d, m, x):
  match d m:
    case 0n 0n:
      {==}
    case 0n 1n+q:
      {==}
    case 1n+p _:
      drop_rep(p, m, x)

law zero_lens:
  for +k: Nat
  for +d: Nat
  {List.replicate(Nat, k, d) == lens(T.Rows.of(k, d, List.replicate(F32, Nat.mul(k, d), 0.0))) : List<&2, Nat>}

def zero_lens(k, d):
  match k:
    case 0n:
      {==}
    case 1n+p:
      %drop_rep(d, Nat.mul(p, d), 0.0) : {d <> List.replicate(Nat, p, d) == List.length(&2, F32, List.take(&2, F32, List.replicate(F32, Nat.add(d, Nat.mul(p, d)), 0.0), d)) <> lens(T.Rows.of(p, d, _)) : List<&2, Nat>}
      %zero_lens(p, d) : {d <> List.replicate(Nat, p, d) == List.length(&2, F32, List.take(&2, F32, List.replicate(F32, Nat.add(d, Nat.mul(p, d)), 0.0), d)) <> _ : List<&2, Nat>}
      %take_rep(d, Nat.mul(p, d), 0.0) : {d <> List.replicate(Nat, p, d) == _ <> List.replicate(Nat, p, d) : List<&2, Nat>}
      {==}

# The zero weights meet the invariant.
law zero_inv:
  for +k: Nat
  for +rate: F32
  for +d: Nat
  for +xs: List<&2, L.Example>
  {List.replicate(Nat, List.length(&2, F32, wts_b(L.Fit.zero(k, d))), List.length(&2, List<&2, F32>, ctx_xc(L.Fit.ctx(k, rate, d, xs)))) == lens(wts_w(L.Fit.zero(k, d))) : List<&2, Nat>}

def zero_inv(k, rate, d, xs):
  %replicate_length(k, 0.0) : {List.replicate(Nat, _, List.length(&2, List<&2, F32>, T.Rows.transpose(d, L.Ex.xs(xs)))) == lens(T.Rows.of(k, d, List.replicate(F32, Nat.mul(k, d), 0.0))) : List<&2, Nat>}
  %transpose_count(d, L.Ex.xs(xs)) : {List.replicate(Nat, k, _) == lens(T.Rows.of(k, d, List.replicate(F32, Nat.mul(k, d), 0.0))) : List<&2, Nat>}
  zero_lens(k, d)

# A fit

def fit_run(+k: Nat, steps: Nat, rate: F32, +d: Nat, +xs: List<&2, L.Example>) -> L.Run:
  L.Train.run(steps, L.Fit.ctx(k, rate, d, xs), L.Fit.zero(k, d))

law fit_cong:
  for +k: Nat
  for +steps: Nat
  for +rate: F32
  for +d: Nat
  for +xs: List<&2, L.Example>
  {List.replicate(Nat, k, d) == List.replicate(Nat, List.length(&2, F32, wts_b(run_wts(fit_run(k, steps, rate, d, xs)))), List.length(&2, List<&2, F32>, ctx_xc(L.Fit.ctx(k, rate, d, xs)))) : List<&2, Nat>}

def fit_cong(k, steps, rate, d, xs):
  %run_b(steps, L.Fit.ctx(k, rate, d, xs), L.Fit.zero(k, d)) : {List.replicate(Nat, k, d) == List.replicate(Nat, _, List.length(&2, List<&2, F32>, T.Rows.transpose(d, L.Ex.xs(xs)))) : List<&2, Nat>}
  %replicate_length(k, 0.0) : {List.replicate(Nat, k, d) == List.replicate(Nat, _, List.length(&2, List<&2, F32>, T.Rows.transpose(d, L.Ex.xs(xs)))) : List<&2, Nat>}
  %transpose_count(d, L.Ex.xs(xs)) : {List.replicate(Nat, k, d) == List.replicate(Nat, k, _) : List<&2, Nat>}
  {==}

law fit_w_shape:
  for +k: Nat
  for +steps: Nat
  for +rate: F32
  for +d: Nat
  for +xs: List<&2, L.Example>
  {List.replicate(Nat, k, d) == lens(wts_w(run_wts(fit_run(k, steps, rate, d, xs)))) : List<&2, Nat>}

def fit_w_shape(k, steps, rate, d, xs):
  Equal.trans(List<&2, Nat>, List.replicate(Nat, k, d),
    List.replicate(Nat, List.length(&2, F32, wts_b(run_wts(fit_run(k, steps, rate, d, xs)))), List.length(&2, List<&2, F32>, ctx_xc(L.Fit.ctx(k, rate, d, xs)))),
    lens(wts_w(run_wts(fit_run(k, steps, rate, d, xs)))),
    fit_cong(k, steps, rate, d, xs),
    run_w(steps, L.Fit.ctx(k, rate, d, xs), L.Fit.zero(k, d), zero_inv(k, rate, d, xs)))

# The tensors of a fit

law append_len:
  for xs: List<&2, F32>
  for +ys: List<&2, F32>
  {Nat.add(List.length(&2, F32, xs), List.length(&2, F32, ys)) == List.length(&2, F32, List.append(&2, F32, xs, ys)) : Nat}

def append_len(xs, ys):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %append_len(t, ys) : {1n+Nat.add(List.length(&2, F32, t), List.length(&2, F32, ys)) == 1n+_ : Nat}
      {==}

law flat_len:
  for rows: List<&2, List<&2, F32>>
  {nat_sum(lens(rows)) == List.length(&2, F32, List.concat(&2, F32, rows)) : Nat}

def flat_len(rows):
  match rows:
    case Nil{}:
      {==}
    case +h <> +t:
      %append_len(h, List.concat(&2, F32, t)) : {Nat.add(List.length(&2, F32, h), nat_sum(lens(t))) == _ : Nat}
      %flat_len(t) : {Nat.add(List.length(&2, F32, h), nat_sum(lens(t))) == Nat.add(List.length(&2, F32, h), _) : Nat}
      {==}

law sum_rep:
  for +k: Nat
  for +d: Nat
  {Nat.mul(k, d) == nat_sum(List.replicate(Nat, k, d)) : Nat}

def sum_rep(k, d):
  match k:
    case 0n:
      {==}
    case 1n+p:
      %sum_rep(p, d) : {Nat.add(d, Nat.mul(p, d)) == Nat.add(d, _) : Nat}
      {==}

law of_w_valid:
  for +k: Nat
  for +d: Nat
  for r: L.Run
  for e: {List.replicate(Nat, k, d) == lens(wts_w(run_wts(r))) : List<&2, Nat>}
  {T.Tensor.valid(L.Model.w(L.Fit.model(L.Fit.of(k, d, r)))) == True{} : Bool}

def of_w_valid(k, d, r, e):
  match r:
    case L.Run{L.Wts{w, b}, losses}:
      %flat_len(w) : {Nat.is_eq(Nat.mul(k, Nat.mul(d, 1n)), _) == True{} : Bool}
      %e : {Nat.is_eq(Nat.mul(k, Nat.mul(d, 1n)), nat_sum(_)) == True{} : Bool}
      %sum_rep(k, d) : {Nat.is_eq(Nat.mul(k, Nat.mul(d, 1n)), _) == True{} : Bool}
      %mul_one(d) : {Nat.is_eq(Nat.mul(k, _), Nat.mul(k, d)) == True{} : Bool}
      is_eq_refl(Nat.mul(k, d))

law of_b_valid:
  for +k: Nat
  for +d: Nat
  for r: L.Run
  for e: {k == List.length(&2, F32, wts_b(run_wts(r))) : Nat}
  {T.Tensor.valid(L.Model.b(L.Fit.model(L.Fit.of(k, d, r)))) == True{} : Bool}

def of_b_valid(k, d, r, e):
  match r:
    case L.Run{L.Wts{w, b}, losses}:
      %e : {Nat.is_eq(Nat.mul(k, 1n), _) == True{} : Bool}
      %mul_one(k) : {Nat.is_eq(_, k) == True{} : Bool}
      is_eq_refl(k)

def Laws.fit_weights_valid(k, steps, rate, d, xs):
  of_w_valid(k, d, fit_run(k, steps, rate, d, xs), fit_w_shape(k, steps, rate, d, xs))

def Laws.fit_biases_valid(k, steps, rate, d, xs):
  of_b_valid(k, d, fit_run(k, steps, rate, d, xs),
    Equal.trans(Nat, k, List.length(&2, F32, wts_b(L.Fit.zero(k, d))),
      List.length(&2, F32, wts_b(run_wts(fit_run(k, steps, rate, d, xs)))),
      replicate_length(k, 0.0),
      run_b(steps, L.Fit.ctx(k, rate, d, xs), L.Fit.zero(k, d))))

