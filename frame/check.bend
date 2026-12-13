# The run-time checks of the frame package. Run from the root of the
# repository: bend frame/check.bend
#
# The checks read examples/iris.csv, with a path that starts at the
# directory where the program runs.

import Base
import ../core/numeric.bend as N
import ./csv.bend as C
import ./frame.bend as F
import ./file.bend as Files
import ./learn.bend as Adapt
import ../learn/check.bend as Learn
import ../tensor/tensor.bend as T

type Check is Data:
  Check{name: String, ok: Bool}

def Row.eq(a: List<&2, String>, b: List<&2, String>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(String.eq(x, y), Row.eq(xt, yt))
    case _ _:
      False{}

def Rows.eq(a: List<&2, List<&2, String>>, b: List<&2, List<&2, String>>) ->
  Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(Row.eq(x, y), Rows.eq(xt, yt))
    case _ _:
      False{}

def decodes(text: String, rows: List<&2, List<&2, String>>) -> Bool:
  Rows.eq(C.Csv.decode(text), rows)

def U32s.eq(a: List<&2, U32>, b: List<&2, U32>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case x <> xt y <> yt:
      Bool.and(U32.is_eq(x, y), U32s.eq(xt, yt))
    case _ _:
      False{}

def fails(r: F.Try(F.Frame)) -> Bool:
  match r:
    case Fail{e}:
      True{}
    case Done{f}:
      False{}

# True when the result is a frame with these counts of rows and columns.
def sized(r: F.Try(F.Frame), rows: Nat, cols: Nat) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{+f}:
      Bool.and(Bool.and(Nat.is_eq(F.Frame.count(f), rows),
        Nat.is_eq(F.Frame.width(f), cols)), F.Frame.valid(f))

def small() -> F.Try(F.Frame):
  F.Frame.read("x,y,name\n1,2,a\n3,4,b\n\n5,6,a\n")

def tensor_of(r: F.Try(F.Frame), names: List<&2, String>) -> F.Try(T.Tensor):
  do F.Try<T.Tensor>:
    f : F.Frame <- r
    g : F.Frame <- F.Frame.select(f, names)
    F.Frame.tensor(g)

def gives(r: F.Try(T.Tensor), shape: List<&2, Nat>, data: List<&2, F32>) ->
  Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{T.Tensor{s, d}}:
      Bool.and(T.Shape.eq(s, shape), N.same(N.SameBits{}, d, data))

def shaped(r: F.Try(T.Tensor), +shape: List<&2, Nat>) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{T.Tensor{s, d}}:
      Bool.and(T.Shape.eq(s, shape), Nat.is_eq(T.Shape.count(shape), List.length(&2, F32, d)))

def tensor_fails(r: F.Try(T.Tensor)) -> Bool:
  match r:
    case Fail{e}:
      True{}
    case Done{t}:
      False{}

def codes_of(r: F.Try(F.Frame), name: String) -> F.Try(F.Codes):
  do F.Try<F.Codes>:
    f : F.Frame <- r
    F.Frame.codes(f, name)

# True when the codes have these names and these ids.
def coded(r: F.Try(F.Codes), names: List<&2, String>, ids: List<&2, U32>) ->
  Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{F.Codes{n, i}}:
      Bool.and(Row.eq(n, names), U32s.eq(i, ids))

# True when each id is less than k.
def below(ids: List<&2, U32>, +k: U32) -> Bool:
  match ids:
    case Nil{}:
      True{}
    case h <> t:
      Bool.and(U32.is_lt(h, k), below(t, k))

# True when there are n ids, with k different names, each id less than k.
def classes(r: F.Try(F.Codes), n: Nat, +k: Nat) -> Bool:
  match r:
    case Fail{e}:
      False{}
    case Done{F.Codes{names, +ids}}:
      Bool.and(Bool.and(Nat.is_eq(List.length(&2, U32, ids), n),
        Nat.is_eq(List.length(&2, String, names), k)),
        below(ids, U32.from_nat(k)))

def rows() -> List<&2, List<&2, String>>:
  [["a", "q\"b", ""], Nil{}, ["", "c,d", "e\nf"], ["\r", " x "]]

def checks() -> List<&2, Check>:
  [
    Check{"decode plain fields", decodes("a,b\n1,2\n", [["a", "b"], ["1", "2"]])},
    Check{"decode with no last end of line", decodes("a,b\n1,2", [["a", "b"], ["1", "2"]])},
    Check{"decode CRLF lines", decodes("a,b\r\n1,2\r\n", [["a", "b"], ["1", "2"]])},
    Check{"decode quoted fields", decodes("\"a,b\",\"say \"\"hi\"\"\"\n", [["a,b", "say \"hi\""]])},
    Check{"decode empty fields", decodes(",x,\n", [["", "x", ""]])},
    Check{"decode an empty line", decodes("a\n\nb\n", [["a"], Nil{}, ["b"]])},
    Check{"encode, then decode", Rows.eq(C.Csv.decode(C.Csv.encode(rows())), rows())},
    Check{"frame skips empty lines", sized(small(), 3n, 3n)},
    Check{"frame refuses a short row", fails(F.Frame.read("a,b\n1,2\n3\n"))},
    Check{"frame refuses no header", fails(F.Frame.read(""))},
    Check{"select and tensor", gives(tensor_of(small(), ["y", "x"]), [3n, 2n], [2.0, 1.0, 4.0, 3.0, 6.0, 5.0])},
    Check{"select refuses a missing name", tensor_fails(tensor_of(small(), ["z"]))},
    Check{"tensor refuses a text column", tensor_fails(tensor_of(small(), ["x", "name"]))},
    Check{"codes", coded(codes_of(small(), "name"), ["a", "b"], [0, 1, 0])},
    Check{"codes refuse a number column", Result.is_fail(&2, &1, F.Error, F.Codes, codes_of(small(), "x"))}
  ]

def iris_tensor(r: F.Try(F.Frame)) -> F.Try(T.Tensor):
  do F.Try<T.Tensor>:
    f : F.Frame <- r
    F.Frame.tensor(F.Frame.nums(f))

def iris(r: F.Try(F.Frame)) -> List<&2, Check>:
  match r:
    case Fail{e}:
      [Check{"iris loads: " ++ F.Error.show(e), False{}}]
    case Done{+f}:
      [
        Check{"iris has 150 rows and 5 columns", sized(Done{f}, 150n, 5n)},
        Check{"iris numbers are a [150, 4] tensor", shaped(iris_tensor(Done{f}), [150n, 4n])},
        Check{"iris has 150 class numbers of 3 classes", classes(codes_of(Done{f}, "target"), 150n, 3n)}
      ]

def line(name: String, ok: Bool) -> String:
  Bool.pick(String, ok, "ok    ", "FAIL  ") ++ name

# Prints each check. Gives the count of checks that failed.
def report(cs: List<&2, Check>, failed: U32) -> IO(U32):
  match cs:
    case Nil{}:
      IO.pure(U32, failed)
    case Check{name, +ok} <> t:
      IO.bind(Unit, U32, IO.print(line(name, ok)),
        u => report(t, (failed + Bool.to_u32(Bool.not(ok)) : U32)))

# The tests that train on the CSV live at the join of frame and learn.
def check_iris(r: F.Try(F.Frame)) -> IO(U32):
  match r:
    case Fail{e}:
      report(iris(Fail{e}), 0)
    case Done{+f}:
      do IO<U32>:
        a : U32 <- report(iris(Done{f}), 0)
        b : U32 <- Learn.report(Learn.iris_of(Adapt.Data.frame(f, "target")), 0)
        return (a + b : U32)

def run() -> IO(U32):
  do IO<U32>:
    a : U32 <- report(checks(), 0)
    r : F.Try(F.Frame) <- Files.Frame.load("examples/iris.csv")
    b : U32 <- check_iris(r)
    return (a + b : U32)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
