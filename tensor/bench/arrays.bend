# The sequential matrix product with the data in a packed Array<U32> (the
# bits of each F32, row-major, the second matrix transposed), against the
# same product on lists.
#
#   bend tensor/bench/arrays.bend -o arrays
#   ./arrays 256 array
#   ./arrays 256 list

import Base
import ../tensor.bend as T

def noise(n: Nat, +seed: U32) -> List<&2, F32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +next = ((seed * 1103515245 : U32) + 12345 : U32)
      (U32.to_f32(((next >> 16n : U32) .&. 255 : U32)) / 255.0 : F32) <> noise(p, next)

def bits(x: F32) -> U32:
  match x:
    case F32{w}:
      U32{w}

def float(u: U32) -> F32:
  match u:
    case U32{w}:
      F32{w}

# The array of a list, from slot i on.
def Arr.fill(xs: List<&2, F32>, a: Array<U32>, +i: U32) -> Array<U32>:
  match xs:
    case Nil{}:
      a
    case h <> t:
      a[i] <- bits(h)
      Arr.fill(t, a, (i + 1 : U32))

type Pair3 is Type:
  Pair3{a: Array<U32>, b: Array<U32>, s: F32}

def Arr.dot.two(ra: Array<U32> & U32, rb: Array<U32> & U32,
  more: Array<U32> -> Array<U32> -> F32 -> Pair3) -> Pair3:
  (a, x) = ra
  (b, y) = rb
  more(a, b, (float(x) * float(y) : F32))

# The dot of n slots of a from ai and of b from bi.
def Arr.dot(+n: Nat, a: Array<U32>, b: Array<U32>, +ai: U32, +bi: U32, acc: F32) ->
  Pair3:
  match n:
    case 0n:
      Pair3{a, b, acc}
    case 1n+p:
      Arr.dot.two(a[ai], b[bi],
        a2 => b2 => xy => Arr.dot(p, a2, b2, (ai + 1 : U32), (bi + 1 : U32), (acc + xy : F32)))

def Arr.cols.next(r: Pair3, acc: F32,
  more: Array<U32> -> Array<U32> -> F32 -> Pair3) -> Pair3:
  match r:
    case Pair3{a, b, d}:
      more(a, b, (acc + d : F32))

# The sum of all the products: row i of a with each row j of b.
def Arr.cols(+j: Nat, +n: Nat, a: Array<U32>, b: Array<U32>, +i: U32, acc: F32) -> Pair3:
  match j:
    case 0n:
      Pair3{a, b, acc}
    case 1n+p:
      +w = U32.from_nat(n)
      Arr.cols.next(Arr.dot(n, a, b, (i * w : U32), (U32.from_nat(p) * w : U32), 0.0), acc,
        a2 => b2 => s => Arr.cols(p, n, a2, b2, i, s))

def Arr.rows.next(r: Pair3, acc: F32, more: Array<U32> -> Array<U32> -> F32 -> F32) -> F32:
  match r:
    case Pair3{a, b, s}:
      more(a, b, (acc + s : F32))

def Arr.rows(+i: Nat, +n: Nat, a: Array<U32>, b: Array<U32>, acc: F32) -> F32:
  match i:
    case 0n:
      acc
    case 1n+p:
      Arr.rows.next(Arr.cols(n, n, a, b, U32.from_nat(p), 0.0), acc,
        a2 => b2 => s => Arr.rows(p, n, a2, b2, s))

def depth(fuel: Nat, +n: Nat, +d: Nat) -> Nat:
  match fuel:
    case 0n:
      d
    case 1n+f:
      Bool.pick(Unit -> Nat, Nat.is_ge(Nat.pow(2n, d), n), u => d, u => depth(f, n, 1n+d))(Unit{})

def data(xs: List<String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> data(t)

def list(+n: Nat) -> F32:
  T.Vec.sum(T.Rows.flat(T.Mat.seq(T.Rows.of(n, n, noise(Nat.mul(n, n), 1)),
    T.Rows.transpose(n, T.Rows.of(n, n, noise(Nat.mul(n, n), 7))))), 0.0)

def array(+n: Nat) -> F32:
  +nn = Nat.mul(n, n)
  +d = depth(64n, nn, 0n)
  Arr.rows(n, n, Arr.fill(noise(nn, 1), [0 : U32^d], 0),
    Arr.fill(T.Rows.flat(T.Rows.transpose(n, T.Rows.of(n, n, noise(nn, 7)))), [0 : U32^d], 0), 0.0)

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = data(raw)
    +n : Nat = Maybe.default(&2, Nat, Nat.read(Maybe.default(&2, String, List.get(&2, String, args, 1n), "128")), 128n)
    +v : String = Maybe.default(&2, String, List.get(&2, String, args, 2n), "array")
    t0 : Nat <- IO.now()
    IO.print("checksum " ++ F32.show(Bool.pick(Unit -> F32, String.eq(v, "list"), u => list(n), u => array(n))(Unit{})))
    t1 : Nat <- IO.now()
    IO.print(v ++ " n=" ++ Nat.show(n) ++ ": " ++ Nat.show(Nat.sub(t1, t0)) ++ " ms")
