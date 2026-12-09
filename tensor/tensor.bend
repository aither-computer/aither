# Tensors: arrays of F32 with a shape, and the operations of linear algebra.
#
# A tensor holds its shape and its data. The data is a flat list in
# row-major order: the last index changes first. An operation on shapes
# that do not fit gives an Error, not a wrong result.
#
#   do Try<Tensor>:
#     a : Tensor <- Tensor.matrix([[1.0, 2.0], [3.0, 4.0]])
#     b : Tensor <- Tensor.matmul(a, a)
#     return b

import Base

type Tensor is Data:
  Tensor{shape: List<&2, Nat>, data: List<&2, F32>}

# The shapes of the operands of op do not fit.
type Error is Data:
  Shape{op: String, left: List<&2, Nat>, right: List<&2, Nat>}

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

def Try.fail(-A: Type, op: String, left: List<&2, Nat>,
  right: List<&2, Nat>) -> Try(A):
  Fail{Shape{op, left, right}}

# Shapes
# ------

# The count of elements of a tensor with this shape.
def Shape.count(shape: List<&2, Nat>) -> Nat:
  match shape:
    case Nil{}:
      1n
    case h <> t:
      Nat.mul(h, Shape.count(t))

def Shape.eq(a: List<&2, Nat>, b: List<&2, Nat>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(Nat.is_eq(x, y), Shape.eq(xt, yt))
    case _ _:
      False{}

def Shape.show(shape: List<&2, Nat>) -> String:
  List.show(~&2, ~Nat, ~Nat.show, shape)

# The place of an index in the data. None when the index is not in the
# shape.
def Shape.offset(shape: List<&2, Nat>, index: List<&2, Nat>, +acc: Nat) ->
  Maybe<&2, Nat>:
  match shape index:
    case Nil{} Nil{}:
      Some{acc}
    case +d <> dt +i <> it:
      Bool.pick(Unit -> Maybe<&2, Nat>, Nat.is_lt(i, d),
        u => Shape.offset(dt, it, Nat.add(Nat.mul(acc, d), i)),
        u => None{})(Unit{})
    case _ _:
      None{}

# Lists of numbers
# ----------------

def Vec.map(~f: F32 -> F32, xs: List<&2, F32>) -> List<&2, F32>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      f(h) <> Vec.map(~f, t)

def Vec.scale(xs: List<&2, F32>, +k: F32) -> List<&2, F32>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      (h * k : F32) <> Vec.scale(t, k)

# f on each pair. The result stops at the end of the shorter list.
def Vec.zip(~f: F32 -> F32 -> F32, xs: List<&2, F32>, ys: List<&2, F32>) ->
  List<&2, F32>:
  match xs ys:
    case x <> xt y <> yt:
      f(x, y) <> Vec.zip(~f, xt, yt)
    case _ _:
      Nil{}

def Vec.sum(xs: List<&2, F32>, acc: F32) -> F32:
  match xs:
    case Nil{}:
      acc
    case h <> t:
      Vec.sum(t, (acc + h : F32))

def Vec.dot(xs: List<&2, F32>, ys: List<&2, F32>, acc: F32) -> F32:
  match xs ys:
    case x <> xt y <> yt:
      Vec.dot(xt, yt, (acc + x * y : F32))
    case _ _:
      acc

def Vec.show(xs: List<&2, F32>) -> String:
  List.show(~&2, ~F32, ~F32.show, xs)

# Rows
# ----

# The data of a matrix as a list of rows.
def Rows.of(rows: Nat, +cols: Nat, +data: List<&2, F32>) ->
  List<&2, List<&2, F32>>:
  match rows:
    case 0n:
      Nil{}
    case 1n+p:
      List.take(&2, F32, data, cols) <>
        Rows.of(p, cols, List.drop(&2, F32, data, cols))

def Rows.flat(rows: List<&2, List<&2, F32>>) -> List<&2, F32>:
  List.concat(&2, F32, rows)

def Rows.head(row: List<&2, F32>) -> F32:
  match row:
    case Nil{}:
      0.0
    case h <> t:
      h

def Rows.heads(rows: List<&2, List<&2, F32>>) -> List<&2, F32>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      Rows.head(h) <> Rows.heads(t)

def Rows.tails(rows: List<&2, List<&2, F32>>) -> List<&2, List<&2, F32>>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      List.tail(&2, F32, h) <> Rows.tails(t)

# The columns of the rows, as rows. cols: the length of each row.
def Rows.transpose(cols: Nat, +rows: List<&2, List<&2, F32>>) ->
  List<&2, List<&2, F32>>:
  match cols:
    case 0n:
      Nil{}
    case 1n+p:
      Rows.heads(rows) <> Rows.transpose(p, Rows.tails(rows))

# True when each row has the length cols.
def Rows.all(rows: List<&2, List<&2, F32>>, +cols: Nat) -> Bool:
  match rows:
    case Nil{}:
      True{}
    case h <> t:
      Bool.and(Nat.is_eq(List.length(&2, F32, h), cols), Rows.all(t, cols))

def Rows.width(rows: List<&2, List<&2, F32>>) -> Nat:
  match rows:
    case Nil{}:
      0n
    case h <> t:
      List.length(&2, F32, h)

def Rows.show.go(rows: List<&2, List<&2, F32>>) -> List<&2, String>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      Vec.show(h) <> Rows.show.go(t)

def Rows.show(rows: List<&2, List<&2, F32>>) -> String:
  "[" ++ String.join(Rows.show.go(rows), ",\n ") ++ "]"

# The matrix product
# ------------------

# One row of the product: the dot of the row with each column.
def Mat.row(+row: List<&2, F32>, cols: List<&2, List<&2, F32>>) ->
  List<&2, F32>:
  match cols:
    case Nil{}:
      Nil{}
    case c <> t:
      Vec.dot(row, c, 0.0) <> Mat.row(row, t)

def Mat.seq(rows: List<&2, List<&2, F32>>, +cols: List<&2, List<&2, F32>>) ->
  List<&2, List<&2, F32>>:
  match rows:
    case Nil{}:
      Nil{}
    case r <> t:
      Mat.row(r, cols) <> Mat.seq(t, cols)

# A copy of a list: new nodes with the same numbers.
def Vec.copy(xs: List<&2, F32>) -> List<&2, F32>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> Vec.copy(t)

def Rows.copy(rows: List<&2, List<&2, F32>>) -> List<&2, List<&2, F32>>:
  match rows:
    case Nil{}:
      Nil{}
    case r <> t:
      Vec.copy(r) <> Rows.copy(t)

# The rows of a matrix cut in halves, to a depth: the parts of the
# parallel product.
type RowTree is Data:
  RowBlock{rows: List<&2, List<&2, F32>>}
  RowFork{left: RowTree, right: RowTree}

def RowTree.of(+depth: Nat, +rows: List<&2, List<&2, F32>>) -> RowTree:
  match depth:
    case 0n:
      RowBlock{rows}
    case 1n+p:
      +half = Nat.div(List.length(&2, List<&2, F32>, rows), 2n)
      RowFork{RowTree.of(p, List.take(&2, List<&2, F32>, rows, half)),
        RowTree.of(p, List.drop(&2, List<&2, F32>, rows, half))}

def RowTree.rows(t: RowTree) -> List<&2, List<&2, F32>>:
  match t:
    case RowBlock{rows}:
      rows
    case RowFork{l, r}:
      List.append(&2, List<&2, F32>, RowTree.rows(l), RowTree.rows(r))

# The product of the blocks of a tree, the two halves of each fork at the
# same time. Each block works on its own copy of its rows and of the
# columns, so the cores do not share the nodes of the lists.
def Mat.tree(t: RowTree, +cols: List<&2, List<&2, F32>>) -> List<&2, List<&2, F32>>:
  match t:
    case RowBlock{rows}:
      Mat.seq(Rows.copy(rows), Rows.copy(cols))
    case RowFork{l, r}:
      a b = Mat.tree(l, cols) Mat.tree(r, cols)
      List.append(&2, List<&2, F32>, a, b)

# The product, with the rows in two halves that run at the same time, to
# the given depth. The tree of blocks is made first: a parallel call whose
# arguments are calls (List.take, List.drop) does not spread over the
# cores (tensor/bench/README.md).
def Mat.par(+depth: Nat, +rows: List<&2, List<&2, F32>>,
  +cols: List<&2, List<&2, F32>>) -> List<&2, List<&2, F32>>:
  Mat.tree(RowTree.of(depth, rows), cols)

# How many times to divide n rows, so that each part has 8 rows or more.
def Mat.depth(fuel: Nat, +n: Nat) -> Nat:
  match fuel:
    case 0n:
      0n
    case 1n+f:
      Bool.pick(Unit -> Nat, Nat.is_lt(n, 16n),
        u => 0n,
        u => 1n+Mat.depth(f, Nat.div(n, 2n)))(Unit{})

# Tensors
# -------

def Tensor.shape(t: Tensor) -> List<&2, Nat>:
  match t:
    case Tensor{shape, data}:
      shape

def Tensor.data(t: Tensor) -> List<&2, F32>:
  match t:
    case Tensor{shape, data}:
      data

def Tensor.rank(t: Tensor) -> Nat:
  List.length(&2, Nat, Tensor.shape(t))

# The count of elements.
def Tensor.size(t: Tensor) -> Nat:
  List.length(&2, F32, Tensor.data(t))

# True when the data has as many elements as the shape tells.
def Tensor.valid(t: Tensor) -> Bool:
  match t:
    case Tensor{shape, data}:
      Nat.is_eq(Shape.count(shape), List.length(&2, F32, data))

# A tensor with each element equal to v.
def Tensor.fill(+shape: List<&2, Nat>, v: F32) -> Tensor:
  Tensor{shape, List.replicate(F32, Shape.count(shape), v)}

def Tensor.zeros(shape: List<&2, Nat>) -> Tensor:
  Tensor.fill(shape, 0.0)

def Tensor.ones(shape: List<&2, Nat>) -> Tensor:
  Tensor.fill(shape, 1.0)

def Tensor.scalar(x: F32) -> Tensor:
  Tensor{Nil{}, [x]}

def Tensor.vector(+xs: List<&2, F32>) -> Tensor:
  Tensor{[List.length(&2, F32, xs)], xs}

# A tensor from a shape and its data in row-major order.
def Tensor.new(+shape: List<&2, Nat>, +data: List<&2, F32>) -> Try(Tensor):
  Bool.pick(Unit -> Try(Tensor),
    Nat.is_eq(Shape.count(shape), List.length(&2, F32, data)),
    u => Done{Tensor{shape, data}},
    u => Try.fail(Tensor, "new", shape, [List.length(&2, F32, data)]))(Unit{})

# A matrix from its rows. All rows must have the same length.
def Tensor.matrix(+rows: List<&2, List<&2, F32>>) -> Try(Tensor):
  +m = List.length(&2, List<&2, F32>, rows)
  +n = Rows.width(rows)
  Bool.pick(Unit -> Try(Tensor), Rows.all(rows, n),
    u => Done{Tensor{[m, n], Rows.flat(rows)}},
    u => Try.fail(Tensor, "matrix", [m, n], Nil{}))(Unit{})

# The element at an index. None when the index is not in the shape.
def Tensor.get.at(data: List<&2, F32>, at: Maybe<&2, Nat>) -> Maybe<&2, F32>:
  match at:
    case None{}:
      None{}
    case Some{n}:
      List.get(&2, F32, data, n)

def Tensor.get(t: Tensor, index: List<&2, Nat>) -> Maybe<&2, F32>:
  match t:
    case Tensor{shape, data}:
      Tensor.get.at(data, Shape.offset(shape, index, 0n))

# f on each element.
def Tensor.map(~f: F32 -> F32, t: Tensor) -> Tensor:
  match t:
    case Tensor{shape, data}:
      Tensor{shape, Vec.map(~f, data)}

# Each element times k.
def Tensor.scale(t: Tensor, k: F32) -> Tensor:
  match t:
    case Tensor{shape, data}:
      Tensor{shape, Vec.scale(data, k)}

# f on each pair of elements of two tensors with the same shape.
def Tensor.zip(~f: F32 -> F32 -> F32, op: String, a: Tensor, b: Tensor) ->
  Try(Tensor):
  match a b:
    case Tensor{+sa, da} Tensor{+sb, db}:
      Bool.pick(Unit -> Try(Tensor), Shape.eq(sa, sb),
        u => Done{Tensor{sa, Vec.zip(~f, da, db)}},
        u => Try.fail(Tensor, op, sa, sb))(Unit{})

def Tensor.add(a: Tensor, b: Tensor) -> Try(Tensor):
  Tensor.zip(~F32.add, "add", a, b)

def Tensor.sub(a: Tensor, b: Tensor) -> Try(Tensor):
  Tensor.zip(~F32.sub, "sub", a, b)

# The product of each pair of elements. Not the matrix product.
def Tensor.mul(a: Tensor, b: Tensor) -> Try(Tensor):
  Tensor.zip(~F32.mul, "mul", a, b)

def Tensor.div(a: Tensor, b: Tensor) -> Try(Tensor):
  Tensor.zip(~F32.div, "div", a, b)

def Tensor.sum(t: Tensor) -> F32:
  Vec.sum(Tensor.data(t), 0.0)

def Tensor.mean(+t: Tensor) -> F32:
  (Tensor.sum(t) / F32.from_nat(Tensor.size(t)) : F32)

# The sum of the products of each pair of elements.
def Tensor.dot(a: Tensor, b: Tensor) -> Try(F32):
  match a b:
    case Tensor{+sa, da} Tensor{+sb, db}:
      Bool.pick(Unit -> Try(F32), Shape.eq(sa, sb),
        u => Done{Vec.dot(da, db, 0.0)},
        u => Try.fail(F32, "dot", sa, sb))(Unit{})

# The same data with an other shape of the same count.
def Tensor.reshape(t: Tensor, +shape: List<&2, Nat>) -> Try(Tensor):
  match t:
    case Tensor{+old, +data}:
      Bool.pick(Unit -> Try(Tensor),
        Nat.is_eq(Shape.count(shape), List.length(&2, F32, data)),
        u => Done{Tensor{shape, data}},
        u => Try.fail(Tensor, "reshape", old, shape))(Unit{})

def Tensor.rows.go(+whole: List<&2, Nat>, shape: List<&2, Nat>,
  data: List<&2, F32>) -> Try(List<&2, List<&2, F32>>):
  match shape:
    case m <> n <> Nil{}:
      Done{Rows.of(m, n, data)}
    case _:
      Try.fail(List<&2, List<&2, F32>>, "rows", whole, Nil{})

# The rows of a matrix.
def Tensor.rows(t: Tensor) -> Try(List<&2, List<&2, F32>>):
  match t:
    case Tensor{+shape, data}:
      Tensor.rows.go(shape, shape, data)

def Tensor.transpose.go(+whole: List<&2, Nat>, shape: List<&2, Nat>,
  data: List<&2, F32>) -> Try(Tensor):
  match shape:
    case +m <> +n <> Nil{}:
      Done{Tensor{[n, m], Rows.flat(Rows.transpose(n, Rows.of(m, n, data)))}}
    case _:
      Try.fail(Tensor, "transpose", whole, Nil{})

# A matrix with its rows and columns exchanged.
def Tensor.transpose(t: Tensor) -> Try(Tensor):
  match t:
    case Tensor{+shape, data}:
      Tensor.transpose.go(shape, shape, data)

def Tensor.matmul.go(+sa: List<&2, Nat>, +sb: List<&2, Nat>,
  a: List<&2, Nat>, b: List<&2, Nat>, da: List<&2, F32>,
  db: List<&2, F32>) -> Try(Tensor):
  match a b:
    case +m <> +k <> Nil{} +j <> +n <> Nil{}:
      Bool.pick(Unit -> Try(Tensor), Nat.is_eq(k, j),
        u => Done{Tensor{[m, n], Rows.flat(Mat.par(Mat.depth(8n, m),
          Rows.of(m, k, da), Rows.transpose(n, Rows.of(j, n, db))))}},
        u => Try.fail(Tensor, "matmul", sa, sb))(Unit{})
    case _ _:
      Try.fail(Tensor, "matmul", sa, sb)

# The matrix product of an m by k matrix and a k by n matrix. The rows of
# the result are computed in parallel.
def Tensor.matmul(a: Tensor, b: Tensor) -> Try(Tensor):
  match a b:
    case Tensor{+sa, da} Tensor{+sb, db}:
      Tensor.matmul.go(sa, sb, sa, sb, da, db)

def Tensor.add_row.rows(rows: List<&2, List<&2, F32>>, +v: List<&2, F32>) ->
  List<&2, F32>:
  match rows:
    case Nil{}:
      Nil{}
    case h <> t:
      List.append(&2, F32, Vec.zip(~F32.add, h, v), Tensor.add_row.rows(t, v))

def Tensor.add_row.go(+sa: List<&2, Nat>, +sb: List<&2, Nat>,
  a: List<&2, Nat>, b: List<&2, Nat>, da: List<&2, F32>,
  db: List<&2, F32>) -> Try(Tensor):
  match a b:
    case +m <> +n <> Nil{} +j <> Nil{}:
      Bool.pick(Unit -> Try(Tensor), Nat.is_eq(n, j),
        u => Done{Tensor{[m, n], Tensor.add_row.rows(Rows.of(m, n, da), db)}},
        u => Try.fail(Tensor, "add_row", sa, sb))(Unit{})
    case _ _:
      Try.fail(Tensor, "add_row", sa, sb)

# The vector v added to each row of the matrix m.
def Tensor.add_row(m: Tensor, v: Tensor) -> Try(Tensor):
  match m v:
    case Tensor{+sa, da} Tensor{+sb, db}:
      Tensor.add_row.go(sa, sb, sa, sb, da, db)

# Text
# ----

def Tensor.show.go(+shape: List<&2, Nat>, +data: List<&2, F32>) -> String:
  match shape:
    case Nil{}:
      "tensor " ++ Vec.show(data)
    case m <> n <> Nil{}:
      "tensor " ++ Shape.show(shape) ++ "\n" ++ Rows.show(Rows.of(m, n, data))
    case _:
      "tensor " ++ Shape.show(shape) ++ "\n" ++ Vec.show(data)

def Tensor.show(t: Tensor) -> String:
  match t:
    case Tensor{shape, data}:
      Tensor.show.go(shape, data)

def Error.show(e: Error) -> String:
  match e:
    case Shape{op, left, right}:
      op ++ ": the shapes " ++ Shape.show(left) ++ " and " ++
        Shape.show(right) ++ " do not fit"

# The text of a result: the tensor, or the error.
def Try.show(r: Try(Tensor)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ Error.show(e)
    case Done{t}:
      Tensor.show(t)
