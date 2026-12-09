# Variants of the parallel matrix product, to show the two causes of the
# small gain of the first version (tensor/bench/README.md). The setup is
# timed apart.
#
#   bend tensor/bench/variants.bend -o variants
#   ./variants 512 <variant> [depth] [--threads N]
#
# seq     the sequential product (T.Mat.seq)
# old     the first T.Mat.par: List.length, then a parallel call whose
#         arguments are List.take and List.drop
# shared  a tree of blocks made first (the fork takes only its fields), but
#         the blocks share the nodes of the columns
# tree    T.Mat.par now: the tree, and a private copy in each block

import Base
import ../tensor.bend as T

def noise(n: Nat, +seed: U32) -> List<&2, F32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +next = ((seed * 1103515245 : U32) + 12345 : U32)
      (U32.to_f32(((next >> 16n : U32) .&. 255 : U32)) / 255.0 : F32) <> noise(p, next)

def Old.par(+depth: Nat, +rows: List<&2, List<&2, F32>>,
  +cols: List<&2, List<&2, F32>>) -> List<&2, List<&2, F32>>:
  match depth:
    case 0n:
      T.Mat.seq(rows, cols)
    case 1n+p:
      +half = Nat.div(List.length(&2, List<&2, F32>, rows), 2n)
      a b = Old.par(p, List.take(&2, List<&2, F32>, rows, half), cols) Old.par(p, List.drop(&2, List<&2, F32>, rows, half), cols)
      List.append(&2, List<&2, F32>, a, b)

def Shared.tree(t: T.RowTree, +cols: List<&2, List<&2, F32>>) -> List<&2, List<&2, F32>>:
  match t:
    case T.RowBlock{rows}:
      T.Mat.seq(rows, cols)
    case T.RowFork{l, r}:
      a b = Shared.tree(l, cols) Shared.tree(r, cols)
      List.append(&2, List<&2, F32>, a, b)

def run.go(k: Nat, +dep: Nat, +rows: List<&2, List<&2, F32>>, +cols: List<&2, List<&2, F32>>) ->
  List<&2, List<&2, F32>>:
  match k:
    case 0n:
      T.Mat.seq(rows, cols)
    case 1n:
      Old.par(dep, rows, cols)
    case 2n:
      Shared.tree(T.RowTree.of(dep, rows), cols)
    case _:
      T.Mat.par(dep, rows, cols)

def Variant.of(+v: String) -> Nat:
  Bool.pick(Nat, String.eq(v, "seq"), 0n, Bool.pick(Nat, String.eq(v, "old"), 1n,
    Bool.pick(Nat, String.eq(v, "shared"), 2n, 3n)))

def data(xs: List<String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> data(t)

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = data(raw)
    +n : Nat = Maybe.default(&2, Nat, Nat.read(Maybe.default(&2, String, List.get(&2, String, args, 1n), "128")), 128n)
    +v : String = Maybe.default(&2, String, List.get(&2, String, args, 2n), "tree")
    +dep : Nat = Maybe.default(&2, Nat, Nat.read(Maybe.default(&2, String, List.get(&2, String, args, 3n), "x")), T.Mat.depth(8n, n))
    t0 : Nat <- IO.now()
    +rows : List<&2, List<&2, F32>> = T.Rows.of(n, n, noise(Nat.mul(n, n), 1))
    +cols : List<&2, List<&2, F32>> = T.Rows.transpose(n, T.Rows.of(n, n, noise(Nat.mul(n, n), 7)))
    IO.print("inputs " ++ F32.show((T.Vec.sum(T.Rows.flat(rows), 0.0) + T.Vec.sum(T.Rows.flat(cols), 0.0) : F32)))
    +t1 : Nat <- IO.now()
    IO.print("checksum " ++ F32.show(T.Vec.sum(T.Rows.flat(run.go(Variant.of(v), dep, rows, cols)), 0.0)))
    t2 : Nat <- IO.now()
    IO.print(v ++ " n=" ++ Nat.show(n) ++ " setup " ++ Nat.show(Nat.sub(t1, t0)) ++ " ms, product " ++ Nat.show(Nat.sub(t2, t1)) ++ " ms")
