# The proofs of core/lemmas/LAWS.bend. Run: bend core/PROOF.bend

import Base
import ./lemmas.bend as L
import ./LAWS.bend as Laws

# Nat: add
# --------

def Laws.nat_add_zero(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %Laws.nat_add_zero(p) : {1n+Nat.add(p, 0n) == 1n+_ : Nat}
      {==}

def Laws.nat_add_succ(a, b):
  match a:
    case 0n:
      {==}
    case 1n+p:
      %Laws.nat_add_succ(p, b) : {1n+Nat.add(p, 1n+b) == 1n+_ : Nat}
      {==}

def Laws.nat_add_comm(a, b):
  match a:
    case 0n:
      Equal.sym(Nat, Nat.add(b, 0n), b, Laws.nat_add_zero(b))
    case 1n+p:
      %Equal.sym(Nat, Nat.add(b, 1n+p), 1n+Nat.add(b, p), Laws.nat_add_succ(b, p)) : {1n+Nat.add(p, b) == _ : Nat}
      %Laws.nat_add_comm(p, b) : {1n+Nat.add(p, b) == 1n+_ : Nat}
      {==}

def Laws.nat_add_assoc(a, b, c):
  match a:
    case 0n:
      {==}
    case 1n+p:
      %Laws.nat_add_assoc(p, b, c) : {1n+Nat.add(Nat.add(p, b), c) == 1n+_ : Nat}
      {==}

def Laws.nat_add_left_comm(a, b, c):
  Equal.trans(Nat, Nat.add(a, Nat.add(b, c)), Nat.add(Nat.add(a, b), c), Nat.add(b, Nat.add(a, c)),
    Equal.sym(Nat, Nat.add(Nat.add(a, b), c), Nat.add(a, Nat.add(b, c)), Laws.nat_add_assoc(a, b, c)),
    Equal.trans(Nat, Nat.add(Nat.add(a, b), c), Nat.add(Nat.add(b, a), c), Nat.add(b, Nat.add(a, c)),
      Equal.cong(Nat, Nat, x => Nat.add(x, c), Nat.add(a, b), Nat.add(b, a), Laws.nat_add_comm(a, b)),
      Laws.nat_add_assoc(b, a, c)))

def Laws.nat_double(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %Equal.sym(Nat, Nat.add(p, 1n+p), 1n+Nat.add(p, p), Laws.nat_add_succ(p, p)) : {2n+Nat.double(p) == 1n+_ : Nat}
      %Laws.nat_double(p) : {2n+Nat.double(p) == 2n+_ : Nat}
      {==}

def Laws.nat_add_right_comm(a, b, c):
  Equal.trans(Nat, Nat.add(Nat.add(a, b), c), Nat.add(a, Nat.add(b, c)), Nat.add(Nat.add(a, c), b),
    Laws.nat_add_assoc(a, b, c),
    Equal.trans(Nat, Nat.add(a, Nat.add(b, c)), Nat.add(a, Nat.add(c, b)), Nat.add(Nat.add(a, c), b),
      Equal.cong(Nat, Nat, x => Nat.add(a, x), Nat.add(b, c), Nat.add(c, b), Laws.nat_add_comm(b, c)),
      Equal.sym(Nat, Nat.add(Nat.add(a, c), b), Nat.add(a, Nat.add(c, b)), Laws.nat_add_assoc(a, c, b))))

def Laws.nat_add_interchange(a, x, b, y):
  Equal.trans(Nat, Nat.add(Nat.add(a, x), Nat.add(b, y)), Nat.add(a, Nat.add(x, Nat.add(b, y))), Nat.add(Nat.add(a, b), Nat.add(x, y)),
    Laws.nat_add_assoc(a, x, Nat.add(b, y)),
    Equal.trans(Nat, Nat.add(a, Nat.add(x, Nat.add(b, y))), Nat.add(a, Nat.add(b, Nat.add(x, y))), Nat.add(Nat.add(a, b), Nat.add(x, y)),
      Equal.cong(Nat, Nat, z => Nat.add(a, z), Nat.add(x, Nat.add(b, y)), Nat.add(b, Nat.add(x, y)), Laws.nat_add_left_comm(x, b, y)),
      Equal.sym(Nat, Nat.add(Nat.add(a, b), Nat.add(x, y)), Nat.add(a, Nat.add(b, Nat.add(x, y))), Laws.nat_add_assoc(a, b, Nat.add(x, y)))))

def Laws.nat_double_add(a, b):
  match a:
    case 0n:
      {==}
    case 1n+p:
      %Laws.nat_double_add(p, b) : {2n+Nat.double(Nat.add(p, b)) == 2n+_ : Nat}
      {==}

# Nat: multiply
# -------------

def Laws.nat_mul_zero(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      Laws.nat_mul_zero(p)

def Laws.nat_mul_one(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %Laws.nat_mul_one(p) : {1n+Nat.mul(p, 1n) == 1n+_ : Nat}
      {==}

def Laws.nat_mul_succ(a, b):
  match a:
    case 0n:
      {==}
    case 1n+p:
      %Equal.sym(Nat, Nat.mul(p, 1n+b), Nat.add(p, Nat.mul(p, b)), Laws.nat_mul_succ(p, b)) : {1n+Nat.add(b, _) == 1n+Nat.add(p, Nat.add(b, Nat.mul(p, b))) : Nat}
      %Laws.nat_add_left_comm(b, p, Nat.mul(p, b)) : {1n+Nat.add(b, Nat.add(p, Nat.mul(p, b))) == 1n+_ : Nat}
      {==}

def Laws.nat_mul_comm(a, b):
  match a:
    case 0n:
      Equal.sym(Nat, Nat.mul(b, 0n), 0n, Laws.nat_mul_zero(b))
    case 1n+p:
      %Equal.sym(Nat, Nat.mul(b, 1n+p), Nat.add(b, Nat.mul(b, p)), Laws.nat_mul_succ(b, p)) : {Nat.add(b, Nat.mul(p, b)) == _ : Nat}
      %Laws.nat_mul_comm(p, b) : {Nat.add(b, Nat.mul(p, b)) == Nat.add(b, _) : Nat}
      {==}

def Laws.nat_add_mul(a, b, c):
  match a:
    case 0n:
      {==}
    case 1n+p:
      %Equal.sym(Nat, Nat.mul(Nat.add(p, b), c), Nat.add(Nat.mul(p, c), Nat.mul(b, c)), Laws.nat_add_mul(p, b, c)) : {Nat.add(c, _) == Nat.add(Nat.add(c, Nat.mul(p, c)), Nat.mul(b, c)) : Nat}
      Equal.sym(Nat, Nat.add(Nat.add(c, Nat.mul(p, c)), Nat.mul(b, c)), Nat.add(c, Nat.add(Nat.mul(p, c), Nat.mul(b, c))),
        Laws.nat_add_assoc(c, Nat.mul(p, c), Nat.mul(b, c)))

# b*a + c*a == a*b + a*c
law mul_add_flip:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  {Nat.add(Nat.mul(b, a), Nat.mul(c, a)) == Nat.add(Nat.mul(a, b), Nat.mul(a, c)) : Nat}

def mul_add_flip(a, b, c):
  %Laws.nat_mul_comm(b, a) : {Nat.add(Nat.mul(b, a), Nat.mul(c, a)) == Nat.add(_, Nat.mul(a, c)) : Nat}
  %Laws.nat_mul_comm(c, a) : {Nat.add(Nat.mul(b, a), Nat.mul(c, a)) == Nat.add(Nat.mul(b, a), _) : Nat}
  {==}

def Laws.nat_mul_add(a, b, c):
  Equal.trans(Nat, Nat.mul(a, Nat.add(b, c)), Nat.mul(Nat.add(b, c), a), Nat.add(Nat.mul(a, b), Nat.mul(a, c)),
    Laws.nat_mul_comm(a, Nat.add(b, c)),
    Equal.trans(Nat, Nat.mul(Nat.add(b, c), a), Nat.add(Nat.mul(b, a), Nat.mul(c, a)), Nat.add(Nat.mul(a, b), Nat.mul(a, c)),
      Laws.nat_add_mul(b, c, a),
      mul_add_flip(a, b, c)))

def Laws.nat_mul_assoc(a, b, c):
  match a:
    case 0n:
      {==}
    case 1n+p:
      %Equal.sym(Nat, Nat.mul(Nat.add(b, Nat.mul(p, b)), c), Nat.add(Nat.mul(b, c), Nat.mul(Nat.mul(p, b), c)), Laws.nat_add_mul(b, Nat.mul(p, b), c)) : {_ == Nat.add(Nat.mul(b, c), Nat.mul(p, Nat.mul(b, c))) : Nat}
      %Laws.nat_mul_assoc(p, b, c) : {Nat.add(Nat.mul(b, c), Nat.mul(Nat.mul(p, b), c)) == Nat.add(Nat.mul(b, c), _) : Nat}
      {==}

def Laws.nat_mul_double(a, b):
  %Equal.sym(Nat, Nat.double(a), Nat.add(a, a), Laws.nat_double(a)) : {Nat.mul(_, b) == Nat.double(Nat.mul(a, b)) : Nat}
  %Equal.sym(Nat, Nat.double(Nat.mul(a, b)), Nat.add(Nat.mul(a, b), Nat.mul(a, b)), Laws.nat_double(Nat.mul(a, b))) : {Nat.mul(Nat.add(a, a), b) == _ : Nat}
  Laws.nat_add_mul(a, a, b)

# Nat: subtract with a floor
# --------------------------

def Laws.nat_sub_zero(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      {==}

def Laws.nat_sub_self(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      Laws.nat_sub_self(p)

def Laws.nat_sub_add(a, b):
  match a:
    case 0n:
      Laws.nat_sub_zero(b)
    case 1n+p:
      Laws.nat_sub_add(p, b)

# Nat: powers of two
# ------------------

def Laws.nat_pow2_add(a, b):
  match a:
    case 0n:
      Equal.sym(Nat, Nat.add(L.Lemmas.pow2(b), 0n), L.Lemmas.pow2(b), Laws.nat_add_zero(L.Lemmas.pow2(b)))
    case 1n+p:
      %Equal.sym(Nat, L.Lemmas.pow2(Nat.add(p, b)), Nat.mul(L.Lemmas.pow2(p), L.Lemmas.pow2(b)), Laws.nat_pow2_add(p, b)) : {Nat.double(_) == Nat.mul(Nat.double(L.Lemmas.pow2(p)), L.Lemmas.pow2(b)) : Nat}
      Equal.sym(Nat, Nat.mul(Nat.double(L.Lemmas.pow2(p)), L.Lemmas.pow2(b)), Nat.double(Nat.mul(L.Lemmas.pow2(p), L.Lemmas.pow2(b))),
        Laws.nat_mul_double(L.Lemmas.pow2(p), L.Lemmas.pow2(b)))

# Nat: order
# ----------

def Laws.nat_lt_irrefl(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      Laws.nat_lt_irrefl(p)

def Laws.nat_lt_succ(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      Laws.nat_lt_succ(p)

def Laws.nat_lt_add_succ(a, b):
  match a:
    case 0n:
      {==}
    case 1n+p:
      Laws.nat_lt_add_succ(p, b)

def Laws.nat_lt_zero(n):
  match n:
    case 0n:
      {==}
    case 1n+p:
      {==}

def Laws.false_ne_true(e):
  %Equal.sym(Bool, False{}, True{}, e) : L.Lemmas.true(_)
  Unit{}

def Laws.absurd(P, x):
  match x:

def Laws.nat_lt_double(x, y, e):
  match x y:
    case 0n 0n:
      Laws.absurd({Nat.is_lt(Nat.double(0n), Nat.double(0n)) == True{} : Bool}, Laws.false_ne_true(e))
    case 0n 1n+q:
      {==}
    case 1n+p 0n:
      Laws.absurd({Nat.is_lt(Nat.double(1n+p), Nat.double(0n)) == True{} : Bool}, Laws.false_ne_true(e))
    case 1n+p 1n+q:
      Laws.nat_lt_double(p, q, e)

def Laws.nat_lt_double_succ(x, y, e):
  match x y:
    case 0n 0n:
      Laws.absurd({Nat.is_lt(1n+Nat.double(0n), Nat.double(0n)) == True{} : Bool}, Laws.false_ne_true(e))
    case 0n 1n+q:
      {==}
    case 1n+p 0n:
      Laws.absurd({Nat.is_lt(1n+Nat.double(1n+p), Nat.double(0n)) == True{} : Bool}, Laws.false_ne_true(e))
    case 1n+p 1n+q:
      Laws.nat_lt_double_succ(p, q, e)

def Laws.nat_lt_succ_right(x, y, e):
  match x y:
    case 0n _:
      {==}
    case 1n+p 0n:
      Laws.absurd({Nat.is_lt(1n+p, 1n) == True{} : Bool}, Laws.false_ne_true(e))
    case 1n+p 1n+q:
      Laws.nat_lt_succ_right(p, q, e)

def Laws.nat_lt_of_add(m, r, bp, e):
  match m:
    case 0n:
      %e : {Nat.is_lt(r, 1n+_) == True{} : Bool}
      Laws.nat_lt_succ(r)
    case 1n+q:
      %e : {Nat.is_lt(r, 1n+_) == True{} : Bool}
      Laws.nat_lt_succ_right(r, 1n+Nat.add(q, r), Laws.nat_lt_of_add(q, r, Nat.add(q, r), {==}))

# Nat: divide and remainder
# -------------------------

# The step of Nat.divmod.go that raises the quotient: r == bp, so
# np + ((1 + bp + M) + 0) == (1 + np) + (M + r).
law go_step0:
  for +np: Nat
  for +bp: Nat
  for +M: Nat
  for +r: Nat
  for e: {r == bp : Nat}
  {Nat.add(np, Nat.add(Nat.add(1n+bp, M), 0n)) == Nat.add(1n+np, Nat.add(M, r)) : Nat}

def go_step0(np, bp, M, r, e):
  %Equal.sym(Nat, r, bp, e) : {Nat.add(np, Nat.add(Nat.add(1n+bp, M), 0n)) == Nat.add(1n+np, Nat.add(M, _)) : Nat}
  %Equal.sym(Nat, Nat.add(Nat.add(1n+bp, M), 0n), Nat.add(1n+bp, M), Laws.nat_add_zero(Nat.add(1n+bp, M))) : {Nat.add(np, _) == Nat.add(1n+np, Nat.add(M, bp)) : Nat}
  %Equal.sym(Nat, Nat.add(np, 1n+Nat.add(bp, M)), 1n+Nat.add(np, Nat.add(bp, M)), Laws.nat_add_succ(np, Nat.add(bp, M))) : {_ == Nat.add(1n+np, Nat.add(M, bp)) : Nat}
  %Laws.nat_add_comm(bp, M) : {1n+Nat.add(np, Nat.add(bp, M)) == 1n+Nat.add(np, _) : Nat}
  {==}

def Laws.nat_divmod_go(n, m, d, r, bp, e):
  match n:
    case 0n:
      {==}
    case 1n+np:
      match m:
        case 0n:
          Equal.trans(Nat,
            Nat.add(Nat.mul(Pair.fst(Nat, Nat, Nat.divmod.go(np, r, 1n+d, 0n)), 1n+bp), Pair.snd(Nat, Nat, Nat.divmod.go(np, r, 1n+d, 0n))),
            Nat.add(np, Nat.add(Nat.add(1n+bp, Nat.mul(d, 1n+bp)), 0n)),
            Nat.add(1n+np, Nat.add(Nat.mul(d, 1n+bp), r)),
            Laws.nat_divmod_go(np, r, 1n+d, 0n, bp, Equal.trans(Nat, Nat.add(r, 0n), r, bp, Laws.nat_add_zero(r), e)),
            go_step0(np, bp, Nat.mul(d, 1n+bp), r, e))
        case 1n+mp:
          Equal.trans(Nat,
            Nat.add(Nat.mul(Pair.fst(Nat, Nat, Nat.divmod.go(np, mp, d, 1n+r)), 1n+bp), Pair.snd(Nat, Nat, Nat.divmod.go(np, mp, d, 1n+r))),
            Nat.add(np, Nat.add(Nat.mul(d, 1n+bp), 1n+r)),
            1n+Nat.add(np, Nat.add(Nat.mul(d, 1n+bp), r)),
            Laws.nat_divmod_go(np, mp, d, 1n+r, bp, Equal.trans(Nat, Nat.add(mp, 1n+r), 1n+Nat.add(mp, r), bp, Laws.nat_add_succ(mp, r), e)),
            Equal.trans(Nat, Nat.add(np, Nat.add(Nat.mul(d, 1n+bp), 1n+r)), Nat.add(np, 1n+Nat.add(Nat.mul(d, 1n+bp), r)), 1n+Nat.add(np, Nat.add(Nat.mul(d, 1n+bp), r)),
              Equal.cong(Nat, Nat, z => Nat.add(np, z), Nat.add(Nat.mul(d, 1n+bp), 1n+r), 1n+Nat.add(Nat.mul(d, 1n+bp), r), Laws.nat_add_succ(Nat.mul(d, 1n+bp), r)),
              Laws.nat_add_succ(np, Nat.add(Nat.mul(d, 1n+bp), r))))

def Laws.nat_divmod_go_lt(n, m, d, r, bp, e):
  match n:
    case 0n:
      Laws.nat_lt_of_add(m, r, bp, e)
    case 1n+np:
      match m:
        case 0n:
          Laws.nat_divmod_go_lt(np, r, 1n+d, 0n, bp, Equal.trans(Nat, Nat.add(r, 0n), r, bp, Laws.nat_add_zero(r), e))
        case 1n+mp:
          Laws.nat_divmod_go_lt(np, mp, d, 1n+r, bp, Equal.trans(Nat, Nat.add(mp, 1n+r), 1n+Nat.add(mp, r), bp, Laws.nat_add_succ(mp, r), e))

def Laws.nat_div_mod(a, bp):
  Equal.trans(Nat,
    Nat.add(Nat.mul(Nat.div(a, 1n+bp), 1n+bp), Nat.mod(a, 1n+bp)),
    Nat.add(a, Nat.add(Nat.mul(0n, 1n+bp), 0n)),
    a,
    Laws.nat_divmod_go(a, bp, 0n, 0n, bp, Laws.nat_add_zero(bp)),
    Laws.nat_add_zero(a))

def Laws.nat_mod_lt(a, bp):
  Laws.nat_divmod_go_lt(a, bp, 0n, 0n, bp, Laws.nat_add_zero(bp))

# Words and U32
# -------------

# (a0 + 2A) + (b0 + 2B) + c0 == (s + 2T) + 2P * C, from the full adder
# a0 + b0 + c0 == s + 2k and the tail A + B + k == T + P * C.
law adc_step:
  for +a0: Nat
  for +b0: Nat
  for +c0: Nat
  for +s: Nat
  for +k: Nat
  for +A: Nat
  for +B: Nat
  for +T: Nat
  for +P: Nat
  for +C: Nat
  for h: {Nat.add(Nat.add(a0, b0), c0) == Nat.add(s, Nat.double(k)) : Nat}
  for ih: {Nat.add(Nat.add(A, B), k) == Nat.add(T, Nat.mul(P, C)) : Nat}
  {Nat.add(Nat.add(Nat.add(a0, Nat.double(A)), Nat.add(b0, Nat.double(B))), c0) == Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)) : Nat}

# 2k + (2A + 2B) == 2((A + B) + k)
law sum3:
  for +A: Nat
  for +B: Nat
  for +k: Nat
  {Nat.add(Nat.double(k), Nat.add(Nat.double(A), Nat.double(B))) == Nat.double(Nat.add(Nat.add(A, B), k)) : Nat}

def sum3(A, B, k):
  Equal.sym(Nat, Nat.double(Nat.add(Nat.add(A, B), k)), Nat.add(Nat.double(k), Nat.add(Nat.double(A), Nat.double(B))),
    Equal.trans(Nat, Nat.double(Nat.add(Nat.add(A, B), k)), Nat.add(Nat.double(Nat.add(A, B)), Nat.double(k)), Nat.add(Nat.double(k), Nat.add(Nat.double(A), Nat.double(B))),
      Laws.nat_double_add(Nat.add(A, B), k),
      Equal.trans(Nat, Nat.add(Nat.double(Nat.add(A, B)), Nat.double(k)), Nat.add(Nat.add(Nat.double(A), Nat.double(B)), Nat.double(k)), Nat.add(Nat.double(k), Nat.add(Nat.double(A), Nat.double(B))),
        Equal.cong(Nat, Nat, x => Nat.add(x, Nat.double(k)), Nat.double(Nat.add(A, B)), Nat.add(Nat.double(A), Nat.double(B)), Laws.nat_double_add(A, B)),
        Laws.nat_add_comm(Nat.add(Nat.double(A), Nat.double(B)), Nat.double(k)))))

def adc_step(a0, b0, c0, s, k, A, B, T, P, C, h, ih):
  Equal.trans(Nat, Nat.add(Nat.add(Nat.add(a0, Nat.double(A)), Nat.add(b0, Nat.double(B))), c0), Nat.add(Nat.add(Nat.add(a0, b0), Nat.add(Nat.double(A), Nat.double(B))), c0), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Equal.cong(Nat, Nat, x => Nat.add(x, c0), Nat.add(Nat.add(a0, Nat.double(A)), Nat.add(b0, Nat.double(B))), Nat.add(Nat.add(a0, b0), Nat.add(Nat.double(A), Nat.double(B))), Laws.nat_add_interchange(a0, Nat.double(A), b0, Nat.double(B))),
    Equal.trans(Nat, Nat.add(Nat.add(Nat.add(a0, b0), Nat.add(Nat.double(A), Nat.double(B))), c0), Nat.add(Nat.add(Nat.add(a0, b0), c0), Nat.add(Nat.double(A), Nat.double(B))), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Laws.nat_add_right_comm(Nat.add(a0, b0), Nat.add(Nat.double(A), Nat.double(B)), c0),
    Equal.trans(Nat, Nat.add(Nat.add(Nat.add(a0, b0), c0), Nat.add(Nat.double(A), Nat.double(B))), Nat.add(Nat.add(s, Nat.double(k)), Nat.add(Nat.double(A), Nat.double(B))), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Equal.cong(Nat, Nat, x => Nat.add(x, Nat.add(Nat.double(A), Nat.double(B))), Nat.add(Nat.add(a0, b0), c0), Nat.add(s, Nat.double(k)), h),
    Equal.trans(Nat, Nat.add(Nat.add(s, Nat.double(k)), Nat.add(Nat.double(A), Nat.double(B))), Nat.add(s, Nat.add(Nat.double(k), Nat.add(Nat.double(A), Nat.double(B)))), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Laws.nat_add_assoc(s, Nat.double(k), Nat.add(Nat.double(A), Nat.double(B))),
    Equal.trans(Nat, Nat.add(s, Nat.add(Nat.double(k), Nat.add(Nat.double(A), Nat.double(B)))), Nat.add(s, Nat.double(Nat.add(Nat.add(A, B), k))), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Equal.cong(Nat, Nat, x => Nat.add(s, x), Nat.add(Nat.double(k), Nat.add(Nat.double(A), Nat.double(B))), Nat.double(Nat.add(Nat.add(A, B), k)), sum3(A, B, k)),
    Equal.trans(Nat, Nat.add(s, Nat.double(Nat.add(Nat.add(A, B), k))), Nat.add(s, Nat.double(Nat.add(T, Nat.mul(P, C)))), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Equal.cong(Nat, Nat, x => Nat.add(s, Nat.double(x)), Nat.add(Nat.add(A, B), k), Nat.add(T, Nat.mul(P, C)), ih),
    Equal.trans(Nat, Nat.add(s, Nat.double(Nat.add(T, Nat.mul(P, C)))), Nat.add(s, Nat.add(Nat.double(T), Nat.double(Nat.mul(P, C)))), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Equal.cong(Nat, Nat, x => Nat.add(s, x), Nat.double(Nat.add(T, Nat.mul(P, C))), Nat.add(Nat.double(T), Nat.double(Nat.mul(P, C))), Laws.nat_double_add(T, Nat.mul(P, C))),
    Equal.trans(Nat, Nat.add(s, Nat.add(Nat.double(T), Nat.double(Nat.mul(P, C)))), Nat.add(Nat.add(s, Nat.double(T)), Nat.double(Nat.mul(P, C))), Nat.add(Nat.add(s, Nat.double(T)), Nat.mul(Nat.double(P), C)),
    Equal.sym(Nat, Nat.add(Nat.add(s, Nat.double(T)), Nat.double(Nat.mul(P, C))), Nat.add(s, Nat.add(Nat.double(T), Nat.double(Nat.mul(P, C)))), Laws.nat_add_assoc(s, Nat.double(T), Nat.double(Nat.mul(P, C)))),
    Equal.cong(Nat, Nat, x => Nat.add(Nat.add(s, Nat.double(T)), x), Nat.double(Nat.mul(P, C)), Nat.mul(Nat.double(P), C), Equal.sym(Nat, Nat.mul(Nat.double(P), C), Nat.double(Nat.mul(P, C)), Laws.nat_mul_double(P, C)))))))))))

def Laws.word_adc_nat(n, a, b, c):
  match n:
    case 0n:
      Equal.sym(Nat, Nat.add(L.Lemmas.bit(c), 0n), L.Lemmas.bit(c), Laws.nat_add_zero(L.Lemmas.bit(c)))
    case 1n+p:
      match a b c:
        case WCon{False{}, +at} WCon{False{}, +bt} False{}:
          adc_step(0n, 0n, 0n, 0n, 0n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, False{})), {==}, Laws.word_adc_nat(p, at, bt, False{}))
        case WCon{False{}, +at} WCon{False{}, +bt} True{}:
          adc_step(0n, 0n, 1n, 1n, 0n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, False{})), {==}, Laws.word_adc_nat(p, at, bt, False{}))
        case WCon{False{}, +at} WCon{True{}, +bt} False{}:
          adc_step(0n, 1n, 0n, 1n, 0n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, False{})), {==}, Laws.word_adc_nat(p, at, bt, False{}))
        case WCon{False{}, +at} WCon{True{}, +bt} True{}:
          adc_step(0n, 1n, 1n, 0n, 1n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, True{})), {==}, Laws.word_adc_nat(p, at, bt, True{}))
        case WCon{True{}, +at} WCon{False{}, +bt} False{}:
          adc_step(1n, 0n, 0n, 1n, 0n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, False{})), {==}, Laws.word_adc_nat(p, at, bt, False{}))
        case WCon{True{}, +at} WCon{False{}, +bt} True{}:
          adc_step(1n, 0n, 1n, 0n, 1n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, True{})), {==}, Laws.word_adc_nat(p, at, bt, True{}))
        case WCon{True{}, +at} WCon{True{}, +bt} False{}:
          adc_step(1n, 1n, 0n, 0n, 1n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, True{})), {==}, Laws.word_adc_nat(p, at, bt, True{}))
        case WCon{True{}, +at} WCon{True{}, +bt} True{}:
          adc_step(1n, 1n, 1n, 1n, 1n, Word.to_nat(p, at), Word.to_nat(p, bt), Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), L.Lemmas.pow2(p), L.Lemmas.bit(L.Lemmas.carry(p, at, bt, True{})), {==}, Laws.word_adc_nat(p, at, bt, True{}))

def Laws.word_to_nat_lt(n, w):
  match n:
    case 0n:
      {==}
    case 1n+p:
      match w:
        case WCon{False{}, +t}:
          Laws.nat_lt_double(Word.to_nat(p, t), L.Lemmas.pow2(p), Laws.word_to_nat_lt(p, t))
        case WCon{True{}, +t}:
          Laws.nat_lt_double_succ(Word.to_nat(p, t), L.Lemmas.pow2(p), Laws.word_to_nat_lt(p, t))

# U32 to Word, as the code defines it. The U32 proofs rewrite with these
# first, so the lemma about Word(32n) matches the goal as written: comparing
# the two forms by evaluation would expand 2^32 (Nat.double recurses on
# unary numbers) and overflow the stack of the checker.
law u32_to_nat_def:
  for +x: Word(32n)
  {U32.to_nat(U32{x}) == Word.to_nat(32n, x) : Nat}

def u32_to_nat_def(x):
  {==}

law u32_add_def:
  for +x: Word(32n)
  for +y: Word(32n)
  {U32.to_nat(U32.add(U32{x}, U32{y})) == Word.to_nat(32n, Word.adc(32n, x, y, False{}, False{})) : Nat}

def u32_add_def(x, y):
  {==}

law u32_carry_def:
  for +x: Word(32n)
  for +y: Word(32n)
  {L.Lemmas.u32_carry(U32{x}, U32{y}) == L.Lemmas.carry(32n, x, y, False{}) : Bool}

def u32_carry_def(x, y):
  {==}

def Laws.u32_add_nat(a, b):
  match a b:
    case U32{+x} U32{+y}:
      %Equal.sym(Nat, U32.to_nat(U32{x}), Word.to_nat(32n, x), u32_to_nat_def(x)) : {Nat.add(_, U32.to_nat(U32{y})) == Nat.add(U32.to_nat(U32.add(U32{x}, U32{y})), Nat.mul(L.Lemmas.pow2(32n), L.Lemmas.bit(L.Lemmas.u32_carry(U32{x}, U32{y})))) : Nat}
      %Equal.sym(Nat, U32.to_nat(U32{y}), Word.to_nat(32n, y), u32_to_nat_def(y)) : {Nat.add(Word.to_nat(32n, x), _) == Nat.add(U32.to_nat(U32.add(U32{x}, U32{y})), Nat.mul(L.Lemmas.pow2(32n), L.Lemmas.bit(L.Lemmas.u32_carry(U32{x}, U32{y})))) : Nat}
      %Equal.sym(Nat, U32.to_nat(U32.add(U32{x}, U32{y})), Word.to_nat(32n, Word.adc(32n, x, y, False{}, False{})), u32_add_def(x, y)) : {Nat.add(Word.to_nat(32n, x), Word.to_nat(32n, y)) == Nat.add(_, Nat.mul(L.Lemmas.pow2(32n), L.Lemmas.bit(L.Lemmas.u32_carry(U32{x}, U32{y})))) : Nat}
      %Equal.sym(Bool, L.Lemmas.u32_carry(U32{x}, U32{y}), L.Lemmas.carry(32n, x, y, False{}), u32_carry_def(x, y)) : {Nat.add(Word.to_nat(32n, x), Word.to_nat(32n, y)) == Nat.add(Word.to_nat(32n, Word.adc(32n, x, y, False{}, False{})), Nat.mul(L.Lemmas.pow2(32n), L.Lemmas.bit(_))) : Nat}
      Equal.trans(Nat, Nat.add(Word.to_nat(32n, x), Word.to_nat(32n, y)), Nat.add(Nat.add(Word.to_nat(32n, x), Word.to_nat(32n, y)), L.Lemmas.bit(False{})),
        Nat.add(Word.to_nat(32n, Word.adc(32n, x, y, False{}, False{})), Nat.mul(L.Lemmas.pow2(32n), L.Lemmas.bit(L.Lemmas.carry(32n, x, y, False{})))),
        Equal.sym(Nat, Nat.add(Nat.add(Word.to_nat(32n, x), Word.to_nat(32n, y)), 0n), Nat.add(Word.to_nat(32n, x), Word.to_nat(32n, y)), Laws.nat_add_zero(Nat.add(Word.to_nat(32n, x), Word.to_nat(32n, y)))),
        Laws.word_adc_nat(32n, x, y, False{}))

def Laws.u32_to_nat_lt(a):
  match a:
    case U32{+x}:
      %Equal.sym(Nat, U32.to_nat(U32{x}), Word.to_nat(32n, x), u32_to_nat_def(x)) : {Nat.is_lt(_, L.Lemmas.pow2(32n)) == True{} : Bool}
      Laws.word_to_nat_lt(32n, x)

# Lists
# -----

def Laws.list_append_nil(A, xs):
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      %Laws.list_append_nil(A, t) : {h <> List.append(&2, A, t, Nil{}) == h <> _ : List<&2, A>}
      {==}

def Laws.list_append_assoc(A, xs, ys, zs):
  match xs:
    case Nil{}:
      {==}
    case +h <> +t:
      %Laws.list_append_assoc(A, t, ys, zs) : {h <> List.append(&2, A, List.append(&2, A, t, ys), zs) == h <> _ : List<&2, A>}
      {==}

def Laws.list_length_append(A, xs, ys):
  match xs:
    case Nil{}:
      {==}
    case h <> +t:
      %Laws.list_length_append(A, t, ys) : {1n+List.length(&2, A, List.append(&2, A, t, ys)) == 1n+_ : Nat}
      {==}

def Laws.list_take_drop(A, xs, n):
  match xs n:
    case Nil{} _:
      {==}
    case h <> t 0n:
      {==}
    case +h <> +t 1n+p:
      %Laws.list_take_drop(A, t, p) : {h <> List.append(&2, A, List.take(&2, A, t, p), List.drop(&2, A, t, p)) == h <> _ : List<&2, A>}
      {==}

def Laws.list_take_append(A, xs, ys):
  match xs:
    case Nil{}:
      match ys:
        case Nil{}:
          {==}
        case h <> t:
          {==}
    case +h <> +t:
      %Laws.list_take_append(A, t, ys) : {h <> List.take(&2, A, List.append(&2, A, t, ys), List.length(&2, A, t)) == h <> _ : List<&2, A>}
      {==}

def Laws.list_drop_append(A, xs, ys):
  match xs:
    case Nil{}:
      match ys:
        case Nil{}:
          {==}
        case h <> t:
          {==}
    case h <> +t:
      Laws.list_drop_append(A, t, ys)

def Laws.list_length_take(A, xs, n):
  match xs n:
    case Nil{} 0n:
      {==}
    case Nil{} 1n+p:
      {==}
    case h <> t 0n:
      {==}
    case h <> +t 1n+p:
      %Laws.list_length_take(A, t, p) : {1n+List.length(&2, A, List.take(&2, A, t, p)) == 1n+_ : Nat}
      {==}

def Laws.list_length_drop(A, xs, n):
  match xs n:
    case Nil{} _:
      {==}
    case h <> t 0n:
      {==}
    case h <> +t 1n+p:
      Laws.list_length_drop(A, t, p)

def Laws.list_length_replicate(A, n, x):
  match n:
    case 0n:
      {==}
    case 1n+p:
      %Laws.list_length_replicate(A, p, x) : {1n+List.length(&2, A, List.replicate(A, p, x)) == 1n+_ : Nat}
      {==}

def Laws.list_length_set(A, xs, i, x):
  match xs i:
    case Nil{} _:
      {==}
    case h <> t 0n:
      {==}
    case h <> +t 1n+p:
      %Laws.list_length_set(A, t, p, x) : {1n+List.length(&2, A, List.set(&2, A, t, p, x)) == 1n+_ : Nat}
      {==}

def Laws.list_get_set(A, xs, i, x, e):
  match xs i:
    case Nil{} _:
      Laws.absurd({List.get(&2, A, List.set(&2, A, Nil{}, i, x), i) == Some{x} : Maybe<&2, A>},
        Laws.false_ne_true(Equal.trans(Bool, False{}, Nat.is_lt(i, 0n), True{},
          Equal.sym(Bool, Nat.is_lt(i, 0n), False{}, Laws.nat_lt_zero(i)), e)))
    case h <> t 0n:
      {==}
    case h <> +t 1n+p:
      Laws.list_get_set(A, t, p, x, e)
