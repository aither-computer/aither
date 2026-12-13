# The run-time checks of the tensor package. Run: bend tensor/check.bend
#
# The checker does not compute F32 arithmetic, so a proof cannot state the
# value of a sum or a product. These checks compute the values and compare
# them with the known answers.

import Base
import ../core/numeric.bend as N
import ./tensor.bend as T

type Check is Data:
  Check{name: String, ok: Bool}

def compared(name: String, problem: Maybe<&2, String>) -> Check:
  match problem:
    case None{}:
      Check{name, True{}}
    case Some{why}:
      Check{name ++ " (" ++ why ++ ")", False{}}

def number(name: String, rule: N.Rule, got: F32, want: F32) -> Check:
  compared(name, N.first([got], [want], rule, 0n))

def gives(name: String, rule: N.Rule, r: T.Try(T.Tensor),
  shape: List<&2, Nat>, data: List<&2, F32>) -> Check:
  match r:
    case Fail{e}:
      Check{name ++ " (" ++ T.Error.show(e) ++ ")", False{}}
    case Done{T.Tensor{s, d}}:
      compared(name, Bool.pick(Maybe<&2, String>, T.Shape.eq(s, shape),
        N.first(d, data, rule, 0n), Some{"wrong shape"}))

def fails(r: T.Try(T.Tensor)) -> Bool:
  match r:
    case Fail{e}:
      True{}
    case Done{t}:
      False{}

def dot(r: T.Try(F32)) -> Check:
  match r:
    case Fail{e}:
      Check{"dot (" ++ T.Error.show(e) ++ ")", False{}}
    case Done{y}:
      number("dot", N.dot(6n), y, 91.0)

def a() -> T.Try(T.Tensor):
  T.Tensor.matrix([[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]])

def b() -> T.Try(T.Tensor):
  T.Tensor.matrix([[7.0, 8.0], [9.0, 10.0], [11.0, 12.0]])

def ab() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    y : T.Tensor <- b()
    T.Tensor.matmul(x, y)

def aa() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    y : T.Tensor <- a()
    T.Tensor.matmul(x, y)

def at() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    T.Tensor.transpose(x)

def att() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- at()
    T.Tensor.transpose(x)

def a_plus_a() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    y : T.Tensor <- a()
    T.Tensor.add(x, y)

def a_plus_b() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    y : T.Tensor <- b()
    T.Tensor.add(x, y)

def a_times_a() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    y : T.Tensor <- a()
    T.Tensor.mul(x, y)

def a_dot_a() -> T.Try(F32):
  do T.Try<F32>:
    x : T.Tensor <- a()
    y : T.Tensor <- a()
    T.Tensor.dot(x, y)

def a_reshape(shape: List<&2, Nat>) -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    T.Tensor.reshape(x, shape)

def a_add_row() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    T.Tensor.add_row(x, T.Tensor.vector([10.0, 20.0, 30.0]))

def a_scale() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    return T.Tensor.scale(x, 0.5)

def a_square() -> T.Try(T.Tensor):
  do T.Try<T.Tensor>:
    x : T.Tensor <- a()
    return T.Tensor.map(~F32.square, x)

def a_get(index: List<&2, Nat>) -> Maybe<&2, F32>:
  T.Tensor.get(Result.default(&2, &1, T.Error, T.Tensor, a(), T.Tensor.scalar(0.0)), index)

def a_sum() -> F32:
  T.Tensor.sum(Result.default(&2, &1, T.Error, T.Tensor, a(), T.Tensor.scalar(0.0)))

def a_mean() -> F32:
  T.Tensor.mean(Result.default(&2, &1, T.Error, T.Tensor, a(), T.Tensor.scalar(0.0)))

# n numbers between 0 and 1, the same for the same seed.
def noise(n: Nat, +seed: U32) -> List<&2, F32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +next = ((seed * 1103515245 : U32) + 12345 : U32)
      (U32.to_f32(((next >> 16n : U32) .&. 255 : U32)) / 255.0 : F32) <> noise(p, next)

# The product of two 48 by 48 matrices: the parallel rows and the rows in
# sequence must give the same numbers.
def par_is_seq() -> Check:
  +rows = T.Rows.of(48n, 48n, noise(2304n, 1))
  +cols = T.Rows.transpose(48n, T.Rows.of(48n, 48n, noise(2304n, 7)))
  compared("matmul in parallel is matmul in sequence",
    N.first(T.Rows.flat(T.Mat.par(T.Mat.depth(8n, 48n), rows, cols)),
      T.Rows.flat(T.Mat.seq(rows, cols)), N.SameBits{}, 0n))

def maybe_is(m: Maybe<&2, F32>, x: F32) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{y}:
      N.matches(N.SameBits{}, x, y)

# A half spacing at 1 rounds away on each addition. Adding the small
# terms first leaves one spacing. Check that both paths were exercised.
def reordered() -> Bool:
  +half = F32.div(1.0, 16777216.0)
  +a = T.Vec.sum([1.0, half, half], 0.0)
  +b = T.Vec.sum([half, half, 1.0], 0.0)
  Bool.and(F32.is_ne(a, b), N.matches(N.sum(3n), a, b))

def checks() -> List<&2, Check>:
  [
    gives("matrix has shape [2, 3]", N.SameBits{}, a(), [2n, 3n], [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),
    Check{"matrix refuses rows of different length", fails(T.Tensor.matrix([[1.0, 2.0], [3.0]]))},
    Check{"new refuses data of the wrong count", fails(T.Tensor.new([2n, 2n], [1.0, 2.0, 3.0]))},
    Check{"fill is valid", T.Tensor.valid(T.Tensor.zeros([3n, 4n, 5n]))},
    gives("matmul 2x3 by 3x2", N.dot(3n), ab(), [2n, 2n], [58.0, 64.0, 139.0, 154.0]),
    Check{"a one percent error fails a matrix entry", Bool.not(N.matches(N.dot(3n), 58.58, 58.0))},
    Check{"a reordered sum can differ in the last bit", reordered()},
    Check{"matmul refuses 2x3 by 2x3", fails(aa())},
    par_is_seq(),
    gives("transpose", N.SameBits{}, at(), [3n, 2n], [1.0, 4.0, 2.0, 5.0, 3.0, 6.0]),
    gives("transpose two times", N.SameBits{}, att(), [2n, 3n], [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),
    gives("add", N.one(), a_plus_a(), [2n, 3n], [2.0, 4.0, 6.0, 8.0, 10.0, 12.0]),
    Check{"add refuses shapes that differ", fails(a_plus_b())},
    gives("mul is by element", N.one(), a_times_a(), [2n, 3n], [1.0, 4.0, 9.0, 16.0, 25.0, 36.0]),
    gives("scale", N.one(), a_scale(), [2n, 3n], [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]),
    gives("map", N.one(), a_square(), [2n, 3n], [1.0, 4.0, 9.0, 16.0, 25.0, 36.0]),
    dot(a_dot_a()),
    number("sum", N.sum(6n), a_sum(), 21.0),
    number("mean", N.sum(7n), a_mean(), 3.5),
    gives("reshape to [3, 2]", N.SameBits{}, a_reshape([3n, 2n]), [3n, 2n], [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),
    Check{"reshape refuses an other count", fails(a_reshape([4n, 2n]))},
    gives("add_row", N.one(), a_add_row(), [2n, 3n], [11.0, 22.0, 33.0, 14.0, 25.0, 36.0]),
    Check{"get [1, 2]", maybe_is(a_get([1n, 2n]), 6.0)},
    Check{"get refuses an index out of the shape", Maybe.is_none(&2, F32, a_get([2n, 0n]))}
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

def run() -> IO(U32):
  report(checks(), 0)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
