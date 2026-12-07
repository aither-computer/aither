# Times the matrix product of two n by n matrices.
#
#   bend tensor/bench/matmul.bend -o matmul
#   ./matmul 256 par
#   ./matmul 256 seq

import Base
import ../tensor.bend as T

def noise(n: Nat, +seed: U32) -> List<&2, F32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +next = ((seed * 1103515245 : U32) + 12345 : U32)
      (U32.to_f32(((next >> 16n : U32) .&. 255 : U32)) / 255.0 : F32) <> noise(p, next)

def product(par: Bool, +n: Nat) -> List<&2, List<&2, F32>>:
  +rows = T.Rows.of(n, n, noise(Nat.mul(n, n), 1))
  +cols = T.Rows.transpose(n, T.Rows.of(n, n, noise(Nat.mul(n, n), 7)))
  Bool.pick(Unit -> List<&2, List<&2, F32>>, par,
    u => T.Mat.par(T.Mat.depth(8n, n), rows, cols),
    u => T.Mat.seq(rows, cols))(Unit{})

def data(xs: List<String>) -> List<&2, String>:
  match xs:
    case Nil{}:
      Nil{}
    case h <> t:
      h <> data(t)

def arg(args: List<&2, String>, n: Nat, other: String) -> String:
  match args n:
    case Nil{} _:
      other
    case h <> t 0n:
      h
    case h <> t 1n+p:
      arg(t, p, other)

def main() -> IO(Unit):
  do IO<Unit>:
    raw : List<String> <- IO.args()
    +args : List<&2, String> = data(raw)
    n : Nat = Maybe.default(&2, Nat, Nat.read(arg(args, 1n, "128")), 128n)
    par : Bool = String.eq(arg(args, 2n, "par"), "par")
    start : Nat <- IO.now()
    sum : F32 = T.Vec.sum(T.Rows.flat(product(par, n)), 0.0)
    IO.print("checksum " ++ F32.show(sum))
    end : Nat <- IO.now()
    IO.print(Nat.show(Nat.sub(end, start)) ++ " ms")
