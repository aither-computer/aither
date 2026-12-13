# tensor

Arrays of `F32` with a shape, and the operations of linear algebra. All
defs are pure. The tensor implementation imports only Base.

```python
import Base
import ./tensor/tensor.bend as T

def product() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    +a : T.Tensor <- T.Tensor.matrix([[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]])
    b : T.Tensor <- T.Tensor.transpose(a)
    T.Tensor.matmul(a, b)

def main() -> IO(Unit):
  IO.print(T.Try.show(product()))
```

```text
tensor [2, 2]
[[14, 32],
 [32, 77]]
```

## The model

- A `Tensor` holds a shape (`List<&2, Nat>`) and its data (`List<&2, F32>`)
  in row-major order: the last index changes first.
- An operation on shapes that do not fit gives an `Error` with the name of
  the operation and the two shapes. It never gives a wrong result.
- `Try(A)` is the result of an operation that can fail. It is a monad, so a
  `do T.Try<A>:` block stops at the first error.
- A value that a block uses two times needs a `+`: `+a : T.Tensor <- ...`.
- To see a tensor, print it from a `main` that is an `IO`. A `main` that is
  a value is computed by the checker, which does not compute `F32`
  arithmetic.

## The defs

| Def | Result |
| --- | --- |
| `Tensor.new(shape, data)` | A tensor, or an error when the count is wrong. |
| `Tensor.matrix(rows)` | A matrix from rows of the same length. |
| `Tensor.vector(xs)`, `Tensor.scalar(x)` | A tensor of rank 1 or rank 0. |
| `Tensor.fill(shape, v)`, `zeros`, `ones` | A tensor with equal elements. |
| `Tensor.shape`, `rank`, `size`, `data`, `valid` | Facts about a tensor. |
| `Tensor.get(t, index)` | One element, or `None`. |
| `Tensor.map(~f, t)`, `Tensor.scale(t, k)` | A change of each element. |
| `Tensor.add`, `sub`, `mul`, `div` | An operation on each pair of elements. |
| `Tensor.sum`, `mean`, `dot` | One number. |
| `Tensor.reshape(t, shape)` | The same data with an other shape. |
| `Tensor.transpose(m)` | A matrix with rows and columns exchanged. |
| `Tensor.matmul(a, b)` | The matrix product. The rows run in parallel. |
| `Tensor.add_row(m, v)` | The vector `v` added to each row of `m`. |
| `Tensor.rows(m)` | The rows of a matrix as lists. |
| `Tensor.show`, `Try.show`, `Error.show` | Text. |

## Laws and checks

```bash
bend tensor/PROOF.bend    # the laws: must print ALL PROOFS CHECK
bend tensor/check.bend    # the values: each line must start with ok
```

The checker does not compute `F32` arithmetic. Thus the laws are about
structure. `check.bend` uses the [numeric checks](../docs/numeric-checks.md)
of `core` to compare the values at run time. A matrix entry has the tolerance
of one dot product. The parallel and sequential rows must agree bit for bit.

- `par_is_seq`: the parallel matrix product is equal to the sequential
  product, for each depth of the division.
- `product_rows`, `product_cols`, `rows_count`: the product of an m by k
  matrix and a k by n matrix has m rows of n numbers.
- `fill_valid`, `scale_shape`, `scale_size`: `fill` and `scale` keep the
  count of elements equal to the count of the shape.

## Limits

- The data is a linked list. An access by index takes a time in proportion
  to the index.
- There is no broadcast, apart from `add_row`.
- A number literal cannot be negative. Write `F32.neg(1.5)`.
- See [bench/README.md](bench/README.md) for the speed.
