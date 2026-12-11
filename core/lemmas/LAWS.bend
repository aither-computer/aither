# The lemma library, first set (core-14). bend core/PROOF.bend proves each.
#
# A package uses a lemma with two imports: the proofs fill the laws, the
# laws give the names.
#
#   import ../core/lemmas/PROOF.bend as LemmasProof
#   import ../core/lemmas/LAWS.bend as Lm
#   ... Lm.nat_add_comm(a, b) ...
#
# Each law states a fact in its usual direction. To rewrite the other way
# with %e : P, use Equal.sym (CLAUDE.md, "Proofs").

import Base
import ./lemmas.bend as L

# Nat: add
# --------

law nat_add_zero:
  for n: Nat
  {Nat.add(n, 0n) == n : Nat}

law nat_add_succ:
  for a: Nat
  for +b: Nat
  {Nat.add(a, 1n+b) == 1n+Nat.add(a, b) : Nat}

law nat_add_comm:
  for +a: Nat
  for +b: Nat
  {Nat.add(a, b) == Nat.add(b, a) : Nat}

law nat_add_assoc:
  for a: Nat
  for +b: Nat
  for +c: Nat
  {Nat.add(Nat.add(a, b), c) == Nat.add(a, Nat.add(b, c)) : Nat}

law nat_add_left_comm:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  {Nat.add(a, Nat.add(b, c)) == Nat.add(b, Nat.add(a, c)) : Nat}

law nat_double:
  for +n: Nat
  {Nat.double(n) == Nat.add(n, n) : Nat}

law nat_add_right_comm:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  {Nat.add(Nat.add(a, b), c) == Nat.add(Nat.add(a, c), b) : Nat}

# (a + x) + (b + y) == (a + b) + (x + y)
law nat_add_interchange:
  for +a: Nat
  for +x: Nat
  for +b: Nat
  for +y: Nat
  {Nat.add(Nat.add(a, x), Nat.add(b, y)) == Nat.add(Nat.add(a, b), Nat.add(x, y)) : Nat}

law nat_double_add:
  for +a: Nat
  for +b: Nat
  {Nat.double(Nat.add(a, b)) == Nat.add(Nat.double(a), Nat.double(b)) : Nat}

# x < y gives 2x < 2y and 2x + 1 < 2y.
law nat_lt_double:
  for +x: Nat
  for +y: Nat
  for e: {Nat.is_lt(x, y) == True{} : Bool}
  {Nat.is_lt(Nat.double(x), Nat.double(y)) == True{} : Bool}

law nat_lt_double_succ:
  for +x: Nat
  for +y: Nat
  for e: {Nat.is_lt(x, y) == True{} : Bool}
  {Nat.is_lt(1n+Nat.double(x), Nat.double(y)) == True{} : Bool}

law nat_lt_succ_right:
  for +x: Nat
  for +y: Nat
  for e: {Nat.is_lt(x, y) == True{} : Bool}
  {Nat.is_lt(x, 1n+y) == True{} : Bool}

# r is at most m + r: from m + r == bp, r < bp + 1.
law nat_lt_of_add:
  for +m: Nat
  for +r: Nat
  for +bp: Nat
  for e: {Nat.add(m, r) == bp : Nat}
  {Nat.is_lt(r, 1n+bp) == True{} : Bool}

# Nat: multiply
# -------------

law nat_mul_zero:
  for n: Nat
  {Nat.mul(n, 0n) == 0n : Nat}

law nat_mul_one:
  for n: Nat
  {Nat.mul(n, 1n) == n : Nat}

law nat_mul_succ:
  for +a: Nat
  for +b: Nat
  {Nat.mul(a, 1n+b) == Nat.add(a, Nat.mul(a, b)) : Nat}

law nat_mul_comm:
  for +a: Nat
  for +b: Nat
  {Nat.mul(a, b) == Nat.mul(b, a) : Nat}

# (a + b) * c
law nat_add_mul:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  {Nat.mul(Nat.add(a, b), c) == Nat.add(Nat.mul(a, c), Nat.mul(b, c)) : Nat}

# a * (b + c)
law nat_mul_add:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  {Nat.mul(a, Nat.add(b, c)) == Nat.add(Nat.mul(a, b), Nat.mul(a, c)) : Nat}

law nat_mul_assoc:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  {Nat.mul(Nat.mul(a, b), c) == Nat.mul(a, Nat.mul(b, c)) : Nat}

law nat_mul_double:
  for +a: Nat
  for +b: Nat
  {Nat.mul(Nat.double(a), b) == Nat.double(Nat.mul(a, b)) : Nat}

# Nat: subtract with a floor
# --------------------------

law nat_sub_zero:
  for n: Nat
  {Nat.sub(n, 0n) == n : Nat}

law nat_sub_self:
  for n: Nat
  {Nat.sub(n, n) == 0n : Nat}

law nat_sub_add:
  for a: Nat
  for +b: Nat
  {Nat.sub(Nat.add(a, b), a) == b : Nat}

# Nat: divide and remainder
# -------------------------
#
# A divisor that is not zero is written 1n+bp. Nat.divmod.go(n, m, d, r)
# counts n down; m counts down to the next step of the quotient d, and r is
# the remainder so far, so m + r == bp.

law nat_divmod_go:
  for +n: Nat
  for +m: Nat
  for +d: Nat
  for +r: Nat
  for +bp: Nat
  for +e: {Nat.add(m, r) == bp : Nat}
  {Nat.add(Nat.mul(Pair.fst(Nat, Nat, Nat.divmod.go(n, m, d, r)), 1n+bp), Pair.snd(Nat, Nat, Nat.divmod.go(n, m, d, r))) == Nat.add(n, Nat.add(Nat.mul(d, 1n+bp), r)) : Nat}

law nat_divmod_go_lt:
  for +n: Nat
  for +m: Nat
  for +d: Nat
  for +r: Nat
  for +bp: Nat
  for e: {Nat.add(m, r) == bp : Nat}
  {Nat.is_lt(Pair.snd(Nat, Nat, Nat.divmod.go(n, m, d, r)), 1n+bp) == True{} : Bool}

# a == (a / b) * b + a mod b, for b == 1n+bp.
law nat_div_mod:
  for +a: Nat
  for +bp: Nat
  {Nat.add(Nat.mul(Nat.div(a, 1n+bp), 1n+bp), Nat.mod(a, 1n+bp)) == a : Nat}

law nat_mod_lt:
  for +a: Nat
  for +bp: Nat
  {Nat.is_lt(Nat.mod(a, 1n+bp), 1n+bp) == True{} : Bool}

# Nat: powers of two
# ------------------

law nat_pow2_add:
  for +a: Nat
  for +b: Nat
  {L.Lemmas.pow2(Nat.add(a, b)) == Nat.mul(L.Lemmas.pow2(a), L.Lemmas.pow2(b)) : Nat}

# Nat: order
# ----------

law nat_lt_irrefl:
  for n: Nat
  {Nat.is_lt(n, n) == False{} : Bool}

law nat_lt_succ:
  for n: Nat
  {Nat.is_lt(n, 1n+n) == True{} : Bool}

law nat_lt_add_succ:
  for a: Nat
  for +b: Nat
  {Nat.is_lt(a, Nat.add(a, 1n+b)) == True{} : Bool}

law nat_lt_zero:
  for n: Nat
  {Nat.is_lt(n, 0n) == False{} : Bool}

# A proof of {False{} == True{}} proves anything: pass the result of
# false_ne_true to absurd, with the goal as P.
law false_ne_true:
  for e: {False{} == True{} : Bool}
  Empty

law absurd:
  for -P: Type
  for x: Empty
  P

# Words and U32
# -------------
#
# Word(n) is a list of n bits, the low bit first; U32 is U32{Word(32n)}.
# The checker does not reduce U32 arithmetic on a variable, so a law about
# U32 goes through Word.to_nat and U32.to_nat.

# The adder of Word.add against Nat: the sum and the carry in equal the
# result and the carry out times 2^n.
law word_adc_nat:
  for +n: Nat
  for +a: Word(n)
  for +b: Word(n)
  for +c: Bool
  {Nat.add(Nat.add(Word.to_nat(n, a), Word.to_nat(n, b)), L.Lemmas.bit(c)) == Nat.add(Word.to_nat(n, Word.adc(n, a, b, False{}, c)), Nat.mul(L.Lemmas.pow2(n), L.Lemmas.bit(L.Lemmas.carry(n, a, b, c)))) : Nat}

law word_to_nat_lt:
  for +n: Nat
  for +w: Word(n)
  {Nat.is_lt(Word.to_nat(n, w), L.Lemmas.pow2(n)) == True{} : Bool}

# U32.add against Nat: a + b == (a + b mod 2^32) + 2^32 * carry.
law u32_add_nat:
  for +a: U32
  for +b: U32
  {Nat.add(U32.to_nat(a), U32.to_nat(b)) == Nat.add(U32.to_nat(U32.add(a, b)), Nat.mul(L.Lemmas.pow2(32n), L.Lemmas.bit(L.Lemmas.u32_carry(a, b)))) : Nat}

law u32_to_nat_lt:
  for +a: U32
  {Nat.is_lt(U32.to_nat(a), L.Lemmas.pow2(32n)) == True{} : Bool}

# Lists
# -----

law list_append_nil:
  for -A: Data
  for +xs: List<&2, A>
  {List.append(&2, A, xs, Nil{}) == xs : List<&2, A>}

law list_append_assoc:
  for -A: Data
  for xs: List<&2, A>
  for +ys: List<&2, A>
  for +zs: List<&2, A>
  {List.append(&2, A, List.append(&2, A, xs, ys), zs) == List.append(&2, A, xs, List.append(&2, A, ys, zs)) : List<&2, A>}

law list_length_append:
  for -A: Data
  for xs: List<&2, A>
  for +ys: List<&2, A>
  {List.length(&2, A, List.append(&2, A, xs, ys)) == Nat.add(List.length(&2, A, xs), List.length(&2, A, ys)) : Nat}

# The split lemma of a parallel let: the first n items, then the rest.
law list_take_drop:
  for -A: Data
  for +xs: List<&2, A>
  for +n: Nat
  {List.append(&2, A, List.take(&2, A, xs, n), List.drop(&2, A, xs, n)) == xs : List<&2, A>}

law list_take_append:
  for -A: Data
  for +xs: List<&2, A>
  for +ys: List<&2, A>
  {List.take(&2, A, List.append(&2, A, xs, ys), List.length(&2, A, xs)) == xs : List<&2, A>}

law list_drop_append:
  for -A: Data
  for +xs: List<&2, A>
  for +ys: List<&2, A>
  {List.drop(&2, A, List.append(&2, A, xs, ys), List.length(&2, A, xs)) == ys : List<&2, A>}

law list_length_take:
  for -A: Data
  for +xs: List<&2, A>
  for +n: Nat
  {List.length(&2, A, List.take(&2, A, xs, n)) == Nat.min(n, List.length(&2, A, xs)) : Nat}

law list_length_drop:
  for -A: Data
  for +xs: List<&2, A>
  for +n: Nat
  {List.length(&2, A, List.drop(&2, A, xs, n)) == Nat.sub(List.length(&2, A, xs), n) : Nat}

law list_length_replicate:
  for -A: Data
  for +n: Nat
  for +x: A
  {List.length(&2, A, List.replicate(A, n, x)) == n : Nat}

law list_length_set:
  for -A: Data
  for +xs: List<&2, A>
  for +i: Nat
  for +x: A
  {List.length(&2, A, List.set(&2, A, xs, i, x)) == List.length(&2, A, xs) : Nat}

# Item i of a list after set at i is the new value, for i below the length.
law list_get_set:
  for -A: Data
  for +xs: List<&2, A>
  for +i: Nat
  for +x: A
  for e: {Nat.is_lt(i, List.length(&2, A, xs)) == True{} : Bool}
  {List.get(&2, A, List.set(&2, A, xs, i, x), i) == Some{x} : Maybe<&2, A>}
