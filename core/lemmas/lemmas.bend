# The definitions that the lemmas of core/lemmas talk about.
#
# Keep 2^32 folded as Lemmas.pow2(32n): a large closed constant can make
# the checker go exponential (bendlang/bend#993).

import Base

# 2 to the power n.
def Lemmas.pow2(n: Nat) -> Nat:
  match n:
    case 0n:
      1n
    case 1n+p:
      Nat.double(Lemmas.pow2(p))

# 1n for True, 0n for False.
def Lemmas.bit(b: Bool) -> Nat:
  match b:
    case False{}:
      0n
    case True{}:
      1n

# The carry out of a full adder.
def Lemmas.carry1(a: Bool, +b: Bool, +c: Bool) -> Bool:
  match a:
    case False{}:
      Bool.and(b, c)
    case True{}:
      Bool.or(b, c)

# The carry out of Word.adc(n, a, b, False{}, c), the adder of Word.add.
def Lemmas.carry(n: Nat, a: Word(n), b: Word(n), c: Bool) -> Bool:
  match n:
    case 0n:
      c
    case 1n+p:
      match a b:
        case WCon{ab, at} WCon{bb, bt}:
          Lemmas.carry(p, at, bt, Lemmas.carry1(ab, bb, c))

# The carry out of U32.add(a, b).
def Lemmas.u32_carry(a: U32, b: U32) -> Bool:
  match a b:
    case U32{x} U32{y}:
      Lemmas.carry(32n, x, y, False{})

# Empty when b is False: refutes {False{} == True{}}.
def Lemmas.true(b: Bool) -> Type:
  match b:
    case False{}:
      Empty
    case True{}:
      Unit
