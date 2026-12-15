# frame

Tables of data with named columns, read from CSV. A column holds numbers
(`F32`) or text. The table operations import Base and `tensor`.

```python
import Base
import ./frame/frame.bend as F
import ./tensor/tensor.bend as T

def text() -> String:
  "name,x,y\na,1,2\nb,3,4\n"

def matrix() -> F.Try(T.Tensor):
  do F.Try<T.Tensor>:
    f : F.Frame <- F.Frame.read(text())
    g : F.Frame <- F.Frame.select(f, ["y", "x"])
    F.Frame.tensor(g)

def show(r: F.Try(T.Tensor)) -> String:
  match r:
    case Fail{e}:
      "error: " ++ F.Error.show(e)
    case Done{t}:
      T.Tensor.show(t)

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(F.Try.show(F.Frame.read(text())))
    IO.print(show(matrix()))
```

```text
name  x  y
a     1  2
b     3  4
2 rows, 3 columns
tensor [2, 2]
[[2, 1],
 [4, 3]]
```

The notebook [`examples/frame.bend`](../examples/frame.bend) loads
`examples/iris.csv`.

## The model

- `csv.bend` is the CSV parser and printer. `frame.bend` is the table. The
  parser and table operations are pure. Import `file.bend` for `Frame.load`
  in `IO` and `learn.bend` for `Data.frame` and `Try.frame`, which convert
  frame data for the [classifier](../learn/README.md).
- The parser reads fields with no quotes, quoted fields with a doubled
  quote (`""`) inside, and lines that end in `\n` or `\r\n`. It never
  fails: a quote that does not close ends at the end of the text.
- The first row is the header. Each other row must have one field for each
  name, or `Frame.of` gives a `Width` error with the line of the row. An
  empty line is skipped.
- A column is `Num` when `F32.read` reads each of its fields, and `Text`
  when not. A column with one empty field is text.
- `Try(A)` is the result of an operation that can fail. It is a monad, as
  in `tensor`.

## The defs

| Def | Result |
| --- | --- |
| `Csv.decode(text)`, `Csv.encode(rows)` | Rows of text fields from CSV text, and back. |
| `Frame.read(text)`, `Frame.of(rows)` | A frame from CSV text or from rows. |
| `Frame.load(path)` in `file.bend` | A frame from a CSV file, in `IO`. |
| `Frame.count`, `width`, `names`, `columns`, `valid` | Facts about a frame. |
| `Frame.column(f, name)` | One column, or a `Missing` error. |
| `Frame.select(f, names)` | The columns with these names, in this order. |
| `Frame.nums(f)` | The number columns. |
| `Frame.head(f, n)` | The first `n` rows. |
| `Frame.tensor(f)` | A matrix with one row for each row. Each column must hold numbers. |
| `Frame.codes(f, name)` | The class names of a text column, and a class number (`U32`) for each row. |
| `Frame.show`, `Try.show`, `Error.show` | Text. |

## Laws and checks

```bash
bend frame/PROOF.bend    # the laws: must print ALL PROOFS CHECK
bend frame/check.bend    # the values: each line must start with ok
```

Run `check.bend` from the root of the repository: it reads
`examples/iris.csv`.

- `round_trip`: rows that go to CSV text and back do not change. This is
  true for each text, with commas, quotes and line ends in it.
- `build_valid`: each column of a frame has one value for each row.
- `column_size`: a column has one value for each field, as numbers or as
  text.
- `codes_count`: a text column gives one class number for each row.

## Limits

- The data is a linked list, and a `String` is a list of characters. A file
  of some megabytes is slow. #59 made the matrix product of `tensor` fast; the frame still uses lists.
- A number column cannot have a missing value.
- There is no group, join or sort.
- The parser is a part of this package. `codec-01` (#94) will be the
  shared CSV reader for bytes.
