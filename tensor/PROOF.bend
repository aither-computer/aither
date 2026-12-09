# The proofs of the laws in LAWS.bend. Run: bend tensor/PROOF.bend

import Base
import ./tensor.bend as T
import ./LAWS.bend as Laws

# Valid tensors
# -------------

# A number is equal to itself.
law is_eq_refl:
  for n: Nat
  {Nat.is_eq(n, n) == True{} : Bool}

def is_eq_refl(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      is_eq_refl(p)

# n copies of a value are a list of length n.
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

def Laws.fill_valid(shape, v):
  %replicate_length(T.Shape.count(shape), v) : {Nat.is_eq(T.Shape.count(shape), _) == True{} : Bool}
  is_eq_refl(T.Shape.count(shape))

def Laws.scale_shape(t, k):
  match t:
    case T.Tensor{shape, data}:
      {==}

law scale_length:
  for +xs: List<&2, F32>
  for +k: F32
  {List.length(&2, F32, T.Vec.scale(xs, k)) == List.length(&2, F32, xs) : Nat}

def scale_length(xs, k):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %scale_length(t, k) : {1n+List.length(&2, F32, T.Vec.scale(t, k)) == 1n+_ : Nat}
      {==}

def Laws.scale_size(t, k):
  match t:
    case T.Tensor{shape, data}:
      scale_length(data, k)

# The matrix product
# ------------------

def Laws.rows_count(m, cols, data):
  match m:
    case 0n:
      {==}
    case 1n+p:
      %Laws.rows_count(p, cols, List.drop(&2, F32, data, cols)) : {1n+List.length(&2, List<&2, F32>, T.Rows.of(p, cols, List.drop(&2, F32, data, cols))) == 1n+_ : Nat}
      {==}

def Laws.product_rows(rows, cols):
  match rows:
    case Nil{}:
      {==}
    case h <> t:
      %Laws.product_rows(t, cols) : {1n+List.length(&2, List<&2, F32>, T.Mat.seq(t, cols)) == 1n+_ : Nat}
      {==}

def Laws.product_cols(row, cols):
  match cols:
    case Nil{}:
      {==}
    case h <> t:
      %Laws.product_cols(row, t) : {1n+List.length(&2, F32, T.Mat.row(row, t)) == 1n+_ : Nat}
      {==}

# The first n rows, then the rows after them, are all the rows.
law take_drop:
  for +xs: List<&2, List<&2, F32>>
  for +n: Nat
  {List.append(&2, List<&2, F32>, List.take(&2, List<&2, F32>, xs, n), List.drop(&2, List<&2, F32>, xs, n)) == xs : List<&2, List<&2, F32>>}

def take_drop(xs, n):
  match xs n:
    case Nil{} _:
      {==}
    case h <> t 0n:
      {==}
    case h <> t 1n+p:
      %take_drop(t, p) : {h <> List.append(&2, List<&2, F32>, List.take(&2, List<&2, F32>, t, p), List.drop(&2, List<&2, F32>, t, p)) == h <> _ : List<&2, List<&2, F32>>}
      {==}

# The product of two parts of the rows, joined, is the product of the
# joined rows.
law seq_split:
  for +xs: List<&2, List<&2, F32>>
  for +ys: List<&2, List<&2, F32>>
  for +cols: List<&2, List<&2, F32>>
  {List.append(&2, List<&2, F32>, T.Mat.seq(xs, cols), T.Mat.seq(ys, cols)) == T.Mat.seq(List.append(&2, List<&2, F32>, xs, ys), cols) : List<&2, List<&2, F32>>}

def seq_split(xs, ys, cols):
  match xs:
    case Nil{}:
      {==}
    case h <> t:
      %seq_split(t, ys, cols) : {T.Mat.row(h, cols) <> List.append(&2, List<&2, F32>, T.Mat.seq(t, cols), T.Mat.seq(ys, cols)) == T.Mat.row(h, cols) <> _ : List<&2, List<&2, F32>>}
      {==}

# The half of the rows where RowTree.of divides them.
def half(rows: List<&2, List<&2, F32>>) -> Nat:
  Nat.div(List.length(&2, List<&2, F32>, rows), 2n)

# A copy is the list.
law copy_vec:
  for +xs: List<&2, F32>
  {xs == T.Vec.copy(xs) : List<&2, F32>}

def copy_vec(xs):
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      %copy_vec(t) : {h <> t == h <> _ : List<&2, F32>}
      {==}

law copy_rows:
  for +rows: List<&2, List<&2, F32>>
  {rows == T.Rows.copy(rows) : List<&2, List<&2, F32>>}

def copy_rows(rows):
  match rows:
    case Nil{}:
      {==}
    case +r <> +t:
      %copy_vec(r) : {r <> t == _ <> T.Rows.copy(t) : List<&2, List<&2, F32>>}
      %copy_rows(t) : {r <> t == r <> _ : List<&2, List<&2, F32>>}
      {==}

# The rows of the tree of a matrix are its rows.
law rows_tree:
  for +depth: Nat
  for +rows: List<&2, List<&2, F32>>
  {rows == T.RowTree.rows(T.RowTree.of(depth, rows)) : List<&2, List<&2, F32>>}

def rows_tree(depth, rows):
  match depth:
    case 0n:
      {==}
    case 1n+p:
      %rows_tree(p, List.take(&2, List<&2, F32>, rows, half(rows))) : {rows == List.append(&2, List<&2, F32>, _, T.RowTree.rows(T.RowTree.of(p, List.drop(&2, List<&2, F32>, rows, half(rows))))) : List<&2, List<&2, F32>>}
      %rows_tree(p, List.drop(&2, List<&2, F32>, rows, half(rows))) : {rows == List.append(&2, List<&2, F32>, List.take(&2, List<&2, F32>, rows, half(rows)), _) : List<&2, List<&2, F32>>}
      Equal.sym(List<&2, List<&2, F32>>, List.append(&2, List<&2, F32>, List.take(&2, List<&2, F32>, rows, half(rows)), List.drop(&2, List<&2, F32>, rows, half(rows))), rows, take_drop(rows, half(rows)))

# The product of the blocks of a tree is the product of its rows.
law tree_seq:
  for +t: T.RowTree
  for +cols: List<&2, List<&2, F32>>
  {T.Mat.tree(t, cols) == T.Mat.seq(T.RowTree.rows(t), cols) : List<&2, List<&2, F32>>}

def tree_seq(t, cols):
  match t:
    case T.RowBlock{+rows}:
      %copy_rows(rows) : {T.Mat.seq(_, T.Rows.copy(cols)) == T.Mat.seq(rows, cols) : List<&2, List<&2, F32>>}
      %copy_rows(cols) : {T.Mat.seq(rows, _) == T.Mat.seq(rows, cols) : List<&2, List<&2, F32>>}
      {==}
    case T.RowFork{+l, +r}:
      %seq_split(T.RowTree.rows(l), T.RowTree.rows(r), cols) : {List.append(&2, List<&2, F32>, T.Mat.tree(l, cols), T.Mat.tree(r, cols)) == _ : List<&2, List<&2, F32>>}
      %tree_seq(l, cols) : {List.append(&2, List<&2, F32>, T.Mat.tree(l, cols), T.Mat.tree(r, cols)) == List.append(&2, List<&2, F32>, _, T.Mat.seq(T.RowTree.rows(r), cols)) : List<&2, List<&2, F32>>}
      %tree_seq(r, cols) : {List.append(&2, List<&2, F32>, T.Mat.tree(l, cols), T.Mat.tree(r, cols)) == List.append(&2, List<&2, F32>, T.Mat.tree(l, cols), _) : List<&2, List<&2, F32>>}
      {==}

def Laws.par_is_seq(depth, rows, cols):
  %Equal.sym(List<&2, List<&2, F32>>, rows, T.RowTree.rows(T.RowTree.of(depth, rows)), rows_tree(depth, rows)) : {T.Mat.tree(T.RowTree.of(depth, rows), cols) == T.Mat.seq(_, cols) : List<&2, List<&2, F32>>}
  tree_seq(T.RowTree.of(depth, rows), cols)
