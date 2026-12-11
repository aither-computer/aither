# The law of W64.add against Nat (spike #66). Run from the repository root:
# bend docs/spikes/w64/PROOF.bend (the root PROOF.bend does not import it).
#
# to_nat(x, w) is the meaning of a W64 for x = 2^32: hi * x + lo. It is a
# statement only: at run time a Nat result of 2^48 or more (above 2^48 - 1)
# stops the program. The law
# takes x with the hypothesis x == pow2(32n), so that 2^32 stays a variable
# (bendlang/bend#993): the checker expands a closed 2^32 when it compares
# two terms that hold it, and its stack overflows.

import Base
import ./w64.bend as W

def pow2(n: Nat) -> Nat:
  match n:
    case 0n:
      1n
    case 1n+p:
      Nat.double(pow2(p))

def to_nat(x: Nat, w: W.W64) -> Nat:
  match w:
    case W.W64{h, l}:
      Nat.add(Nat.mul(U32.to_nat(h), x), U32.to_nat(l))

# The value of the sum of two W64 is the sum of their values mod 2^64.
law add_nat:
  for +x: Nat
  for +hx: {x == pow2(32n) : Nat}
  for a: W.W64
  for b: W.W64
  {to_nat(x, W.W64.add(a, b)) == Nat.mod(Nat.add(to_nat(x, a), to_nat(x, b)), Nat.mul(x, x)) : Nat}
