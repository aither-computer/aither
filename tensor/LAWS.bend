# The laws of the tensor package. bend tensor/PROOF.bend checks that each
# one holds.
#
# The checker does not compute F32 arithmetic, so these laws are about the
# structure of the results: shapes, counts, and the parallel product. The
# values are checked at run time in check.bend.

import Base
import ./tensor.bend as T

# Valid tensors
# -------------
#
# A tensor is valid when its data has as many elements as its shape tells.

# fill makes a valid tensor.
law fill_valid:
  for +shape: List<&2, Nat>
  for +v: F32
  {T.Tensor.valid(T.Tensor.fill(shape, v)) == True{} : Bool}

# scale keeps the shape.
law scale_shape:
  for t: T.Tensor
  for k: F32
  {T.Tensor.shape(T.Tensor.scale(t, k)) == T.Tensor.shape(t) : List<&2, Nat>}

# scale keeps the count of elements.
law scale_size:
  for t: T.Tensor
  for +k: F32
  {T.Tensor.size(T.Tensor.scale(t, k)) == T.Tensor.size(t) : Nat}

# The matrix product
# ------------------

# The data of an m by n matrix gives m rows.
law rows_count:
  for m: Nat
  for +cols: Nat
  for +data: List<&2, F32>
  {List.length(&2, List<&2, F32>, T.Rows.of(m, cols, data)) == m : Nat}

# The product has one row for each row of the left matrix.
law product_rows:
  for rows: List<&2, List<&2, F32>>
  for +cols: List<&2, List<&2, F32>>
  {List.length(&2, List<&2, F32>, T.Mat.seq(rows, cols)) == List.length(&2, List<&2, F32>, rows) : Nat}

# Each row of the product has one number for each column of the right
# matrix.
law product_cols:
  for +row: List<&2, F32>
  for cols: List<&2, List<&2, F32>>
  {List.length(&2, F32, T.Mat.row(row, cols)) == List.length(&2, List<&2, F32>, cols) : Nat}

# The product that runs in parallel is the product that runs in sequence,
# for each depth of the division.
law par_is_seq:
  for +depth: Nat
  for +rows: List<&2, List<&2, F32>>
  for +cols: List<&2, List<&2, F32>>
  {T.Mat.par(depth, rows, cols) == T.Mat.seq(rows, cols) : List<&2, List<&2, F32>>}
