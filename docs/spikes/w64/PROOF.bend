# The proof of the law add_nat (LAWS.bend). Run from the repository root:
# bend docs/spikes/w64/PROOF.bend (the root PROOF.bend does not import it).
#
# 1. Nat: the lemmas of add, double and mul that the steps need.
# 2. Word(n): the ripple adder of Base (Word.adc) against Nat, for every n:
#    the sum plus the carry out times 2^n is a + b + carry in (adc_nat);
#    the compare "sum below a" is the carry out (adc_cmp); a word is
#    below 2^n (word_bound).
# 3. U32: the same lemmas at n = 32, with 2^32 as the variable x.
# 4. W64: the algebra of the two halves (halves), the bound x^2
#    (w64_bound), and Nat.mod of a value below x^2 (mod_wrap).
#
# No lemma assumes a fact of U32 arithmetic: U32 add and compare are
# proved on the Word(32n) that U32 holds. The one hypothesis is x == 2^32.

import Base
import ./w64.bend as W
import ./LAWS.bend as Laws

# 1. Nat
# ------

law add_zero_r:
  for +x: Nat
  {Nat.add(x, 0n) == x : Nat}

def add_zero_r(x):
  match x:
    case 0n:
      {==}
    case 1n+p:
      Equal.cong(Nat, Nat, y => 1n+y, Nat.add(p, 0n), p, add_zero_r(p))

law add_succ_r:
  for +x: Nat
  for +y: Nat
  {Nat.add(x, 1n+y) == 1n+Nat.add(x, y) : Nat}

def add_succ_r(x, y):
  match x:
    case 0n:
      {==}
    case 1n+p:
      Equal.cong(Nat, Nat, z => 1n+z, Nat.add(p, 1n+y), 1n+Nat.add(p, y), add_succ_r(p, y))

law add_comm:
  for +x: Nat
  for +y: Nat
  {Nat.add(x, y) == Nat.add(y, x) : Nat}

def add_comm(x, y):
  match x:
    case 0n:
      Equal.sym(Nat, Nat.add(y, 0n), y, add_zero_r(y))
    case 1n+p:
      Equal.trans(Nat, 1n+Nat.add(p, y), 1n+Nat.add(y, p), Nat.add(y, 1n+p),
        Equal.cong(Nat, Nat, z => 1n+z, Nat.add(p, y), Nat.add(y, p), add_comm(p, y)),
        Equal.sym(Nat, Nat.add(y, 1n+p), 1n+Nat.add(y, p), add_succ_r(y, p)))

law add_assoc:
  for +x: Nat
  for +y: Nat
  for +z: Nat
  {Nat.add(Nat.add(x, y), z) == Nat.add(x, Nat.add(y, z)) : Nat}

def add_assoc(x, y, z):
  match x:
    case 0n:
      {==}
    case 1n+p:
      Equal.cong(Nat, Nat, w => 1n+w, Nat.add(Nat.add(p, y), z), Nat.add(p, Nat.add(y, z)),
        add_assoc(p, y, z))

law dadd:
  for +x: Nat
  for +y: Nat
  {Nat.double(Nat.add(x, y)) == Nat.add(Nat.double(x), Nat.double(y)) : Nat}

def dadd(x, y):
  match x:
    case 0n:
      {==}
    case 1n+p:
      Equal.cong(Nat, Nat, w => 2n+w, Nat.double(Nat.add(p, y)),
        Nat.add(Nat.double(p), Nat.double(y)), dadd(p, y))

law mul_add_r:
  for +x: Nat
  for +y: Nat
  for +z: Nat
  {Nat.mul(Nat.add(x, y), z) == Nat.add(Nat.mul(x, z), Nat.mul(y, z)) : Nat}

def mul_add_r(x, y, z):
  match x:
    case 0n:
      {==}
    case 1n+p:
      Equal.trans(Nat, Nat.add(z, Nat.mul(Nat.add(p, y), z)),
        Nat.add(z, Nat.add(Nat.mul(p, z), Nat.mul(y, z))),
        Nat.add(Nat.add(z, Nat.mul(p, z)), Nat.mul(y, z)),
        Equal.cong(Nat, Nat, w => Nat.add(z, w), Nat.mul(Nat.add(p, y), z),
          Nat.add(Nat.mul(p, z), Nat.mul(y, z)), mul_add_r(p, y, z)),
        Equal.sym(Nat, Nat.add(Nat.add(z, Nat.mul(p, z)), Nat.mul(y, z)),
          Nat.add(z, Nat.add(Nat.mul(p, z), Nat.mul(y, z))), add_assoc(z, Nat.mul(p, z), Nat.mul(y, z))))

# (a + b) + (c + d) == (a + c) + (b + d)
law swap4:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  for +d: Nat
  {Nat.add(Nat.add(a, b), Nat.add(c, d)) == Nat.add(Nat.add(a, c), Nat.add(b, d)) : Nat}

def swap4(a, b, c, d):
  Equal.trans(Nat, Nat.add(Nat.add(a, b), Nat.add(c, d)), Nat.add(a, Nat.add(b, Nat.add(c, d))),
    Nat.add(Nat.add(a, c), Nat.add(b, d)),
    add_assoc(a, b, Nat.add(c, d)),
    Equal.trans(Nat, Nat.add(a, Nat.add(b, Nat.add(c, d))), Nat.add(a, Nat.add(c, Nat.add(b, d))),
      Nat.add(Nat.add(a, c), Nat.add(b, d)),
      Equal.cong(Nat, Nat, w => Nat.add(a, w), Nat.add(b, Nat.add(c, d)), Nat.add(c, Nat.add(b, d)),
        Equal.trans(Nat, Nat.add(b, Nat.add(c, d)), Nat.add(Nat.add(b, c), d), Nat.add(c, Nat.add(b, d)),
          Equal.sym(Nat, Nat.add(Nat.add(b, c), d), Nat.add(b, Nat.add(c, d)), add_assoc(b, c, d)),
          Equal.trans(Nat, Nat.add(Nat.add(b, c), d), Nat.add(Nat.add(c, b), d), Nat.add(c, Nat.add(b, d)),
            Equal.cong(Nat, Nat, w => Nat.add(w, d), Nat.add(b, c), Nat.add(c, b), add_comm(b, c)),
            add_assoc(c, b, d)))),
      Equal.sym(Nat, Nat.add(Nat.add(a, c), Nat.add(b, d)), Nat.add(a, Nat.add(c, Nat.add(b, d))),
        add_assoc(a, c, Nat.add(b, d)))))

# (a + b) + (c + d) == (a + d) + (c + b)
law shuf:
  for +a: Nat
  for +b: Nat
  for +c: Nat
  for +d: Nat
  {Nat.add(Nat.add(a, b), Nat.add(c, d)) == Nat.add(Nat.add(a, d), Nat.add(c, b)) : Nat}

def shuf(a, b, c, d):
  Equal.trans(Nat, Nat.add(Nat.add(a, b), Nat.add(c, d)), Nat.add(Nat.add(a, b), Nat.add(d, c)),
    Nat.add(Nat.add(a, d), Nat.add(c, b)),
    Equal.cong(Nat, Nat, w => Nat.add(Nat.add(a, b), w), Nat.add(c, d), Nat.add(d, c), add_comm(c, d)),
    Equal.trans(Nat, Nat.add(Nat.add(a, b), Nat.add(d, c)), Nat.add(Nat.add(a, d), Nat.add(b, c)),
      Nat.add(Nat.add(a, d), Nat.add(c, b)),
      swap4(a, b, d, c),
      Equal.cong(Nat, Nat, w => Nat.add(Nat.add(a, d), w), Nat.add(b, c), Nat.add(c, b), add_comm(b, c))))

# 2. Word(n)
# ----------

def bit(c: Bool) -> Nat:
  match c:
    case False{}:
      0n
    case True{}:
      1n

# k times x, for a bit k.
def ovr(k: Bool, x: Nat) -> Nat:
  match k:
    case False{}:
      0n
    case True{}:
      x

# The carry out of Word.adc(n, a, b, False{}, c).
def carry(n: Nat, a: Word(n), b: Word(n), c: Bool) -> Bool:
  match n:
    case 0n:
      c
    case 1n+p:
      match a b:
        case WCon{ab, at} WCon{bb, bt}:
          carry(p, at, bt, Pair.snd(Bool, Bool, Bool.full_add(ab, bb, c)))

law over_succ:
  for +p: Nat
  for +k: Bool
  {ovr(k, Laws.pow2(1n+p)) == Nat.double(ovr(k, Laws.pow2(p))) : Nat}

def over_succ(p, k):
  match k:
    case False{}:
      {==}
    case True{}:
      {==}

law bit_x:
  for +k: Bool
  for +x: Nat
  {Nat.mul(bit(k), x) == ovr(k, x) : Nat}

def bit_x(k, x):
  match k:
    case False{}:
      {==}
    case True{}:
      add_zero_r(x)

law bit_sq:
  for +k: Bool
  for +x: Nat
  {Nat.mul(bit(k), Nat.mul(x, x)) == Nat.mul(ovr(k, x), x) : Nat}

def bit_sq(k, x):
  match k:
    case False{}:
      {==}
    case True{}:
      add_zero_r(Nat.mul(x, x))

# One bit of the adder, in Nat: from the tail (t + o == k + (a + b)) to
# the doubled tail.
law step:
  for +t: Nat
  for +o: Nat
  for +a: Nat
  for +b: Nat
  for +k: Bool
  for ih: {Nat.add(t, o) == Nat.add(bit(k), Nat.add(a, b)) : Nat}
  {Nat.add(Nat.double(t), Nat.double(o)) ==
    Nat.add(Nat.double(bit(k)), Nat.add(Nat.double(a), Nat.double(b))) : Nat}

def step(t, o, a, b, k, ih):
  Equal.trans(Nat, Nat.add(Nat.double(t), Nat.double(o)), Nat.double(Nat.add(t, o)),
    Nat.add(Nat.double(bit(k)), Nat.add(Nat.double(a), Nat.double(b))),
    Equal.sym(Nat, Nat.double(Nat.add(t, o)), Nat.add(Nat.double(t), Nat.double(o)), dadd(t, o)),
    Equal.trans(Nat, Nat.double(Nat.add(t, o)), Nat.double(Nat.add(bit(k), Nat.add(a, b))),
      Nat.add(Nat.double(bit(k)), Nat.add(Nat.double(a), Nat.double(b))),
      Equal.cong(Nat, Nat, w => Nat.double(w), Nat.add(t, o), Nat.add(bit(k), Nat.add(a, b)), ih),
      Equal.trans(Nat, Nat.double(Nat.add(bit(k), Nat.add(a, b))),
        Nat.add(Nat.double(bit(k)), Nat.double(Nat.add(a, b))),
        Nat.add(Nat.double(bit(k)), Nat.add(Nat.double(a), Nat.double(b))),
        dadd(bit(k), Nat.add(a, b)),
        Equal.cong(Nat, Nat, w => Nat.add(Nat.double(bit(k)), w), Nat.double(Nat.add(a, b)),
          Nat.add(Nat.double(a), Nat.double(b)), dadd(a, b)))))

# The step with the carry weight of bit p + 1.
law step_over:
  for +p: Nat
  for +t: Nat
  for +a: Nat
  for +b: Nat
  for +q: Bool
  for +k: Bool
  for ih: {Nat.add(t, ovr(q, Laws.pow2(p))) == Nat.add(bit(k), Nat.add(a, b)) : Nat}
  {Nat.add(Nat.double(t), ovr(q, Laws.pow2(1n+p))) ==
    Nat.add(Nat.double(bit(k)), Nat.add(Nat.double(a), Nat.double(b))) : Nat}

def step_over(p, t, a, b, q, k, ih):
  Equal.trans(Nat, Nat.add(Nat.double(t), ovr(q, Laws.pow2(1n+p))), Nat.add(Nat.double(t), Nat.double(ovr(q, Laws.pow2(p)))),
    Nat.add(Nat.double(bit(k)), Nat.add(Nat.double(a), Nat.double(b))),
    Equal.cong(Nat, Nat, w => Nat.add(Nat.double(t), w), ovr(q, Laws.pow2(1n+p)), Nat.double(ovr(q, Laws.pow2(p))),
      over_succ(p, q)),
    step(t, ovr(q, Laws.pow2(p)), a, b, k, ih))

law adc_nat:
  for +n: Nat
  for +a: Word(n)
  for +b: Word(n)
  for +c: Bool
  {Nat.add(Word.to_nat(n, Word.adc(n, a, b, False{}, c)), ovr(carry(n, a, b, c), Laws.pow2(n))) ==
    Nat.add(bit(c), Nat.add(Word.to_nat(n, a), Word.to_nat(n, b))) : Nat}

def adc_nat(n, a, b, c):
  match n:
    case 0n:
      match a b c:
        case WNil{} WNil{} False{}:
          {==}
        case WNil{} WNil{} True{}:
          {==}
    case 1n+p:
      match a b c:
        case WCon{False{}, at} WCon{False{}, bt} False{}:
          step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), Word.to_nat(p, at),
            Word.to_nat(p, bt), carry(p, at, bt, False{}), False{}, adc_nat(p, at, bt, False{}))
        case WCon{True{}, at} WCon{False{}, bt} False{}:
          Equal.cong(Nat, Nat, w => 1n+w,
            Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, False{}))), ovr(carry(p, at, bt, False{}), Laws.pow2(1n+p))),
            Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
            step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), Word.to_nat(p, at),
              Word.to_nat(p, bt), carry(p, at, bt, False{}), False{}, adc_nat(p, at, bt, False{})))
        case WCon{False{}, at} WCon{False{}, bt} True{}:
          Equal.cong(Nat, Nat, w => 1n+w,
            Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, False{}))), ovr(carry(p, at, bt, False{}), Laws.pow2(1n+p))),
            Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
            step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), Word.to_nat(p, at),
              Word.to_nat(p, bt), carry(p, at, bt, False{}), False{}, adc_nat(p, at, bt, False{})))
        case WCon{False{}, at} WCon{True{}, bt} False{}:
          Equal.trans(Nat,
            1n+Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, False{}))), ovr(carry(p, at, bt, False{}), Laws.pow2(1n+p))),
            1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
            Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
            Equal.cong(Nat, Nat, w => 1n+w,
              Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, False{}))), ovr(carry(p, at, bt, False{}), Laws.pow2(1n+p))),
              Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
              step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, False{})), Word.to_nat(p, at),
                Word.to_nat(p, bt), carry(p, at, bt, False{}), False{}, adc_nat(p, at, bt, False{}))),
            Equal.sym(Nat, Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
              1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
              add_succ_r(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt)))))
        case WCon{True{}, at} WCon{False{}, bt} True{}:
          step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), Word.to_nat(p, at),
            Word.to_nat(p, bt), carry(p, at, bt, True{}), True{}, adc_nat(p, at, bt, True{}))
        case WCon{True{}, at} WCon{True{}, bt} False{}:
          Equal.trans(Nat,
            Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, True{}))), ovr(carry(p, at, bt, True{}), Laws.pow2(1n+p))),
            2n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
            1n+Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
            step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), Word.to_nat(p, at),
              Word.to_nat(p, bt), carry(p, at, bt, True{}), True{}, adc_nat(p, at, bt, True{})),
            Equal.cong(Nat, Nat, w => 1n+w,
              1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
              Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
              Equal.sym(Nat, Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
                1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
                add_succ_r(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))))))
        case WCon{False{}, at} WCon{True{}, bt} True{}:
          Equal.trans(Nat,
            Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, True{}))), ovr(carry(p, at, bt, True{}), Laws.pow2(1n+p))),
            2n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
            1n+Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
            step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), Word.to_nat(p, at),
              Word.to_nat(p, bt), carry(p, at, bt, True{}), True{}, adc_nat(p, at, bt, True{})),
            Equal.cong(Nat, Nat, w => 1n+w,
              1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
              Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
              Equal.sym(Nat, Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
                1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
                add_succ_r(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))))))
        case WCon{True{}, at} WCon{True{}, bt} True{}:
          Equal.trans(Nat,
            1n+Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, True{}))), ovr(carry(p, at, bt, True{}), Laws.pow2(1n+p))),
            3n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
            2n+Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
            Equal.cong(Nat, Nat, w => 1n+w,
              Nat.add(Nat.double(Word.to_nat(p, Word.adc(p, at, bt, False{}, True{}))), ovr(carry(p, at, bt, True{}), Laws.pow2(1n+p))),
              2n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
              step_over(p, Word.to_nat(p, Word.adc(p, at, bt, False{}, True{})), Word.to_nat(p, at),
                Word.to_nat(p, bt), carry(p, at, bt, True{}), True{}, adc_nat(p, at, bt, True{}))),
            Equal.cong(Nat, Nat, w => 2n+w,
              1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
              Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
              Equal.sym(Nat, Nat.add(Nat.double(Word.to_nat(p, at)), 1n+Nat.double(Word.to_nat(p, bt))),
                1n+Nat.add(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))),
                add_succ_r(Nat.double(Word.to_nat(p, at)), Nat.double(Word.to_nat(p, bt))))))

# The compare that W64.add uses for its carry: with carry in False, "sum
# below a"; with carry in True, "sum at most a". Each is the carry out.
def ok(c: Bool, r: Cmp) -> Bool:
  match c:
    case False{}:
      Cmp.is_lt(r)
    case True{}:
      Cmp.is_le(r)

law fin_ok:
  for +ab: Bool
  for +bb: Bool
  for +c: Bool
  for +r: Cmp
  {ok(c, Word.cmp.fin(Pair.fst(Bool, Bool, Bool.full_add(ab, bb, c)), ab, r)) ==
    ok(Pair.snd(Bool, Bool, Bool.full_add(ab, bb, c)), r) : Bool}

def fin_ok(ab, bb, c, r):
  match ab bb c r:
    case False{} False{} False{} LT{}:
      {==}
    case False{} False{} False{} EQ{}:
      {==}
    case False{} False{} False{} GT{}:
      {==}
    case False{} False{} True{} LT{}:
      {==}
    case False{} False{} True{} EQ{}:
      {==}
    case False{} False{} True{} GT{}:
      {==}
    case False{} True{} False{} LT{}:
      {==}
    case False{} True{} False{} EQ{}:
      {==}
    case False{} True{} False{} GT{}:
      {==}
    case False{} True{} True{} LT{}:
      {==}
    case False{} True{} True{} EQ{}:
      {==}
    case False{} True{} True{} GT{}:
      {==}
    case True{} False{} False{} LT{}:
      {==}
    case True{} False{} False{} EQ{}:
      {==}
    case True{} False{} False{} GT{}:
      {==}
    case True{} False{} True{} LT{}:
      {==}
    case True{} False{} True{} EQ{}:
      {==}
    case True{} False{} True{} GT{}:
      {==}
    case True{} True{} False{} LT{}:
      {==}
    case True{} True{} False{} EQ{}:
      {==}
    case True{} True{} False{} GT{}:
      {==}
    case True{} True{} True{} LT{}:
      {==}
    case True{} True{} True{} EQ{}:
      {==}
    case True{} True{} True{} GT{}:
      {==}

law adc_cmp:
  for +n: Nat
  for +a: Word(n)
  for +b: Word(n)
  for +c: Bool
  {ok(c, Word.cmp(n, Word.adc(n, a, b, False{}, c), a)) == carry(n, a, b, c) : Bool}

def adc_cmp(n, a, b, c):
  match n:
    case 0n:
      match a b c:
        case WNil{} WNil{} False{}:
          {==}
        case WNil{} WNil{} True{}:
          {==}
    case 1n+p:
      match a b:
        case WCon{False{}, at} WCon{bb, bt}:
          Equal.trans(Bool,
            ok(c, Word.cmp.fin(Bool.xor(bb, c), False{}, Word.cmp(p, Word.adc(p, at, bt, False{}, Bool.and(bb, c)), at))),
            ok(Bool.and(bb, c), Word.cmp(p, Word.adc(p, at, bt, False{}, Bool.and(bb, c)), at)),
            carry(p, at, bt, Bool.and(bb, c)),
            fin_ok(False{}, bb, c, Word.cmp(p, Word.adc(p, at, bt, False{}, Bool.and(bb, c)), at)),
            adc_cmp(p, at, bt, Bool.and(bb, c)))
        case WCon{True{}, at} WCon{bb, bt}:
          Equal.trans(Bool,
            ok(c, Word.cmp.fin(Bool.not(Bool.xor(bb, c)), True{}, Word.cmp(p, Word.adc(p, at, bt, False{}, Bool.or(bb, c)), at))),
            ok(Bool.or(bb, c), Word.cmp(p, Word.adc(p, at, bt, False{}, Bool.or(bb, c)), at)),
            carry(p, at, bt, Bool.or(bb, c)),
            fin_ok(True{}, bb, c, Word.cmp(p, Word.adc(p, at, bt, False{}, Bool.or(bb, c)), at)),
            adc_cmp(p, at, bt, Bool.or(bb, c)))

# A word and its complement add up to 2^n - 1: the value is below 2^n.
law word_bound:
  for +n: Nat
  for +w: Word(n)
  {Nat.add(Word.to_nat(n, w), 1n+Word.to_nat(n, Word.not(n, w))) == Laws.pow2(n) : Nat}

def word_bound(n, w):
  match n:
    case 0n:
      match w:
        case WNil{}:
          {==}
    case 1n+p:
      match w:
        case WCon{False{}, t}:
          Equal.trans(Nat, Nat.add(Nat.double(Word.to_nat(p, t)), 2n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
            Nat.double(Nat.add(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t)))), Nat.double(Laws.pow2(p)),
            Equal.sym(Nat, Nat.double(Nat.add(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t)))),
              Nat.add(Nat.double(Word.to_nat(p, t)), 2n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
              dadd(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t)))),
            Equal.cong(Nat, Nat, z => Nat.double(z), Nat.add(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t))),
              Laws.pow2(p), word_bound(p, t)))
        case WCon{True{}, t}:
          Equal.trans(Nat, 1n+Nat.add(Nat.double(Word.to_nat(p, t)), 1n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
            Nat.add(Nat.double(Word.to_nat(p, t)), 2n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
            Nat.double(Laws.pow2(p)),
            Equal.sym(Nat, Nat.add(Nat.double(Word.to_nat(p, t)), 2n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
              1n+Nat.add(Nat.double(Word.to_nat(p, t)), 1n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
              add_succ_r(Nat.double(Word.to_nat(p, t)), 1n+Nat.double(Word.to_nat(p, Word.not(p, t))))),
            Equal.trans(Nat, Nat.add(Nat.double(Word.to_nat(p, t)), 2n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
              Nat.double(Nat.add(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t)))), Nat.double(Laws.pow2(p)),
              Equal.sym(Nat, Nat.double(Nat.add(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t)))),
                Nat.add(Nat.double(Word.to_nat(p, t)), 2n+Nat.double(Word.to_nat(p, Word.not(p, t)))),
                dadd(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t)))),
              Equal.cong(Nat, Nat, z => Nat.double(z), Nat.add(Word.to_nat(p, t), 1n+Word.to_nat(p, Word.not(p, t))),
                Laws.pow2(p), word_bound(p, t))))

# 3. U32
# ------

def carry32(x: U32, y: U32) -> Bool:
  match x y:
    case U32{a} U32{b}:
      carry(32n, a, b, False{})

# The carry weight is x, with x == 2^32. The checker expands a closed
# 2^32 whenever it compares two terms that hold it and are not the same
# text (the machine stack overflows), so 2^32 enters only here, by one
# rewrite to the exact type of adc_nat at n = 32.
law u32_add:
  for +x: Nat
  for hx: {x == Laws.pow2(32n) : Nat}
  for +u: U32
  for +v: U32
  {Nat.add(U32.to_nat(U32.add(u, v)), ovr(carry32(u, v), x)) ==
    Nat.add(U32.to_nat(u), U32.to_nat(v)) : Nat}

def u32_add(x, hx, u, v):
  match u v:
    case U32{a} U32{b}:
      %Equal.sym(Nat, x, Laws.pow2(32n), hx) : {Nat.add(Word.to_nat(32n, Word.adc(32n, a, b, False{}, False{})), ovr(carry(32n, a, b, False{}), _)) == Nat.add(bit(False{}), Nat.add(Word.to_nat(32n, a), Word.to_nat(32n, b))) : Nat}
      adc_nat(32n, a, b, False{})

law u32_lt:
  for +x: U32
  for +y: U32
  {U32.is_lt(U32.add(x, y), x) == carry32(x, y) : Bool}

def u32_lt(x, y):
  match x y:
    case U32{a} U32{b}:
      adc_cmp(32n, a, b, False{})

law u32_bit:
  for +k: Bool
  {U32.to_nat(Bool.to_u32(k)) == bit(k) : Nat}

def u32_bit(k):
  match k:
    case False{}:
      {==}
    case True{}:
      {==}

law u32_bound:
  for +x: Nat
  for hx: {x == Laws.pow2(32n) : Nat}
  for +u: U32
  {Nat.add(U32.to_nat(u), 1n+U32.to_nat(U32.not(u))) == x : Nat}

def u32_bound(x, hx, u):
  match u:
    case U32{a}:
      %Equal.sym(Nat, x, Laws.pow2(32n), hx) : {Nat.add(Word.to_nat(32n, a), 1n+Word.to_nat(32n, Word.not(32n, a))) == _ : Nat}
      word_bound(32n, a)

# 4. W64
# ------

# The two halves, with x = 2^32 as a variable: f1, f3 and f4 are the three
# U32 adds of W64.add (low, high, high plus the carry).
law halves:
  for +h: Nat
  for +l: Nat
  for +s: Nat
  for +ah: Nat
  for +al: Nat
  for +bh: Nat
  for +bl: Nat
  for +x: Nat
  for +kc: Bool
  for +k1: Bool
  for +k2: Bool
  for f1: {Nat.add(l, ovr(kc, x)) == Nat.add(al, bl) : Nat}
  for f3: {Nat.add(s, ovr(k1, x)) == Nat.add(ah, bh) : Nat}
  for f4: {Nat.add(h, ovr(k2, x)) == Nat.add(s, bit(kc)) : Nat}
  {Nat.add(Nat.add(Nat.mul(h, x), l), Nat.mul(Nat.add(bit(k2), bit(k1)), Nat.mul(x, x))) ==
    Nat.add(Nat.add(Nat.mul(ah, x), al), Nat.add(Nat.mul(bh, x), bl)) : Nat}

def halves(h, l, s, ah, al, bh, bl, x, kc, k1, k2, f1, f3, f4):
  +hx = Nat.mul(h, x)
  +m = Nat.mul(x, x)
  +o1 = ovr(k1, x)
  +o2 = ovr(k2, x)
  +oc = ovr(kc, x)
  +o1x = Nat.mul(o1, x)
  +o2x = Nat.mul(o2, x)
  +sx = Nat.mul(s, x)
  +ahx = Nat.mul(ah, x)
  +bhx = Nat.mul(bh, x)
  +b1 = bit(k1)
  +b2 = bit(k2)
  +bc = bit(kc)
  # (b2 + b1) x^2 == o2 x + o1 x
  +ek = Equal.trans(Nat, Nat.mul(Nat.add(b2, b1), m), Nat.add(Nat.mul(b2, m), Nat.mul(b1, m)),
    Nat.add(o2x, o1x),
    mul_add_r(b2, b1, m),
    Equal.trans(Nat, Nat.add(Nat.mul(b2, m), Nat.mul(b1, m)), Nat.add(o2x, Nat.mul(b1, m)),
      Nat.add(o2x, o1x),
      Equal.cong(Nat, Nat, w => Nat.add(w, Nat.mul(b1, m)), Nat.mul(b2, m), o2x, bit_sq(k2, x)),
      Equal.cong(Nat, Nat, w => Nat.add(o2x, w), Nat.mul(b1, m), o1x, bit_sq(k1, x))))
  # h x + o2 x == s x + oc
  +eh = Equal.trans(Nat, Nat.add(hx, o2x), Nat.mul(Nat.add(h, o2), x), Nat.add(sx, oc),
    Equal.sym(Nat, Nat.mul(Nat.add(h, o2), x), Nat.add(hx, o2x), mul_add_r(h, o2, x)),
    Equal.trans(Nat, Nat.mul(Nat.add(h, o2), x), Nat.mul(Nat.add(s, bc), x), Nat.add(sx, oc),
      Equal.cong(Nat, Nat, w => Nat.mul(w, x), Nat.add(h, o2), Nat.add(s, bc), f4),
      Equal.trans(Nat, Nat.mul(Nat.add(s, bc), x), Nat.add(sx, Nat.mul(bc, x)), Nat.add(sx, oc),
        mul_add_r(s, bc, x),
        Equal.cong(Nat, Nat, w => Nat.add(sx, w), Nat.mul(bc, x), oc, bit_x(kc, x)))))
  # s x + o1 x == ah x + bh x
  +es = Equal.trans(Nat, Nat.add(sx, o1x), Nat.mul(Nat.add(s, o1), x), Nat.add(ahx, bhx),
    Equal.sym(Nat, Nat.mul(Nat.add(s, o1), x), Nat.add(sx, o1x), mul_add_r(s, o1, x)),
    Equal.trans(Nat, Nat.mul(Nat.add(s, o1), x), Nat.mul(Nat.add(ah, bh), x), Nat.add(ahx, bhx),
      Equal.cong(Nat, Nat, w => Nat.mul(w, x), Nat.add(s, o1), Nat.add(ah, bh), f3),
      mul_add_r(ah, bh, x)))
  Equal.trans(Nat, Nat.add(Nat.add(hx, l), Nat.mul(Nat.add(b2, b1), m)),
    Nat.add(Nat.add(hx, l), Nat.add(o2x, o1x)), Nat.add(Nat.add(ahx, al), Nat.add(bhx, bl)),
    Equal.cong(Nat, Nat, w => Nat.add(Nat.add(hx, l), w), Nat.mul(Nat.add(b2, b1), m),
      Nat.add(o2x, o1x), ek),
    Equal.trans(Nat, Nat.add(Nat.add(hx, l), Nat.add(o2x, o1x)),
      Nat.add(Nat.add(hx, o2x), Nat.add(l, o1x)), Nat.add(Nat.add(ahx, al), Nat.add(bhx, bl)),
      swap4(hx, l, o2x, o1x),
      Equal.trans(Nat, Nat.add(Nat.add(hx, o2x), Nat.add(l, o1x)),
        Nat.add(Nat.add(sx, oc), Nat.add(l, o1x)), Nat.add(Nat.add(ahx, al), Nat.add(bhx, bl)),
        Equal.cong(Nat, Nat, w => Nat.add(w, Nat.add(l, o1x)), Nat.add(hx, o2x), Nat.add(sx, oc), eh),
        Equal.trans(Nat, Nat.add(Nat.add(sx, oc), Nat.add(l, o1x)),
          Nat.add(Nat.add(sx, o1x), Nat.add(l, oc)), Nat.add(Nat.add(ahx, al), Nat.add(bhx, bl)),
          shuf(sx, oc, l, o1x),
          Equal.trans(Nat, Nat.add(Nat.add(sx, o1x), Nat.add(l, oc)),
            Nat.add(Nat.add(ahx, bhx), Nat.add(l, oc)), Nat.add(Nat.add(ahx, al), Nat.add(bhx, bl)),
            Equal.cong(Nat, Nat, w => Nat.add(w, Nat.add(l, oc)), Nat.add(sx, o1x),
              Nat.add(ahx, bhx), es),
            Equal.trans(Nat, Nat.add(Nat.add(ahx, bhx), Nat.add(l, oc)),
              Nat.add(Nat.add(ahx, bhx), Nat.add(al, bl)), Nat.add(Nat.add(ahx, al), Nat.add(bhx, bl)),
              Equal.cong(Nat, Nat, w => Nat.add(Nat.add(ahx, bhx), w), Nat.add(l, oc),
                Nat.add(al, bl), f1),
              swap4(ahx, bhx, al, bl)))))))

# The value of a W64 is below x^2.
law w64_bound:
  for +h: Nat
  for +l: Nat
  for +dh: Nat
  for +dl: Nat
  for +x: Nat
  for hh: {Nat.add(h, 1n+dh) == x : Nat}
  for hl: {Nat.add(l, 1n+dl) == x : Nat}
  {Nat.add(Nat.add(Nat.mul(h, x), l), 1n+Nat.add(dl, Nat.mul(dh, x))) == Nat.mul(x, x) : Nat}

def w64_bound(h, l, dh, dl, x, hh, hl):
  +hx = Nat.mul(h, x)
  +dhx = Nat.mul(dh, x)
  Equal.trans(Nat, Nat.add(Nat.add(hx, l), 1n+Nat.add(dl, dhx)), Nat.add(hx, Nat.add(l, 1n+Nat.add(dl, dhx))),
    Nat.mul(x, x),
    add_assoc(hx, l, 1n+Nat.add(dl, dhx)),
    Equal.trans(Nat, Nat.add(hx, Nat.add(l, 1n+Nat.add(dl, dhx))), Nat.add(hx, Nat.add(Nat.add(l, 1n+dl), dhx)),
      Nat.mul(x, x),
      Equal.cong(Nat, Nat, z => Nat.add(hx, z), Nat.add(l, 1n+Nat.add(dl, dhx)), Nat.add(Nat.add(l, 1n+dl), dhx),
        Equal.sym(Nat, Nat.add(Nat.add(l, 1n+dl), dhx), Nat.add(l, 1n+Nat.add(dl, dhx)), add_assoc(l, 1n+dl, dhx))),
      Equal.trans(Nat, Nat.add(hx, Nat.add(Nat.add(l, 1n+dl), dhx)), Nat.add(hx, Nat.add(x, dhx)), Nat.mul(x, x),
        Equal.cong(Nat, Nat, z => Nat.add(hx, Nat.add(z, dhx)), Nat.add(l, 1n+dl), x, hl),
        Equal.trans(Nat, Nat.add(hx, Nat.add(x, dhx)), Nat.mul(Nat.add(h, 1n+dh), x), Nat.mul(x, x),
          Equal.sym(Nat, Nat.mul(Nat.add(h, 1n+dh), x), Nat.add(hx, Nat.add(x, dhx)), mul_add_r(h, 1n+dh, x)),
          Equal.cong(Nat, Nat, z => Nat.mul(z, x), Nat.add(h, 1n+dh), x, hh)))))

# Nat.mod: divmod.go(n, m, d, r) counts n down, m down and r up, so r + m
# stays the divisor minus one. When m reaches 0, the next step adds 1 to
# the quotient d, reloads m with r (the divisor minus one) and sets r to 0.
# go_skip runs t steps that do not take the reset: m counts down from
# t + m and can end at 0 (then go_cycles takes the reset step).
law go_skip:
  for +t: Nat
  for +n: Nat
  for +m: Nat
  for +d: Nat
  for +q: Nat
  {Nat.divmod.go(Nat.add(t, n), Nat.add(t, m), d, q) == Nat.divmod.go(n, m, d, Nat.add(t, q)) : Nat & Nat}

def go_skip(t, n, m, d, q):
  match t:
    case 0n:
      {==}
    case 1n+p:
      Equal.trans(Nat & Nat, Nat.divmod.go(Nat.add(p, n), Nat.add(p, m), d, 1n+q),
        Nat.divmod.go(n, m, d, Nat.add(p, 1n+q)), Nat.divmod.go(n, m, d, 1n+Nat.add(p, q)),
        go_skip(p, n, m, d, 1n+q),
        Equal.cong(Nat, Nat & Nat, z => Nat.divmod.go(n, m, d, z), Nat.add(p, 1n+q), 1n+Nat.add(p, q),
          add_succ_r(p, q)))

# 1 + ((r + e) + z) == e + (1 + (r + z))
law mod_shift:
  for +r: Nat
  for +e: Nat
  for +z: Nat
  {1n+Nat.add(Nat.add(r, e), z) == Nat.add(e, 1n+Nat.add(r, z)) : Nat}

def mod_shift(r, e, z):
  Equal.trans(Nat, 1n+Nat.add(Nat.add(r, e), z), 1n+Nat.add(Nat.add(e, r), z), Nat.add(e, 1n+Nat.add(r, z)),
    Equal.cong(Nat, Nat, w => 1n+Nat.add(w, z), Nat.add(r, e), Nat.add(e, r), add_comm(r, e)),
    Equal.trans(Nat, 1n+Nat.add(Nat.add(e, r), z), 1n+Nat.add(e, Nat.add(r, z)), Nat.add(e, 1n+Nat.add(r, z)),
      Equal.cong(Nat, Nat, w => 1n+w, Nat.add(Nat.add(e, r), z), Nat.add(e, Nat.add(r, z)), add_assoc(e, r, z)),
      Equal.sym(Nat, Nat.add(e, 1n+Nat.add(r, z)), 1n+Nat.add(e, Nat.add(r, z)), add_succ_r(e, Nat.add(r, z)))))

# k whole cycles of length 1 + r + e, from the point where r is reached:
# the remainder stays r.
law go_cycles:
  for +k: Nat
  for +r: Nat
  for +e: Nat
  for +d: Nat
  {Pair.snd(Nat, Nat, Nat.divmod.go(Nat.mul(k, 1n+Nat.add(r, e)), e, d, r)) == r : Nat}

def go_cycles(k, r, e, d):
  match k:
    case 0n:
      {==}
    case 1n+j:
      +km = Nat.mul(j, 1n+Nat.add(r, e))
      Equal.trans(Nat, Pair.snd(Nat, Nat, Nat.divmod.go(1n+Nat.add(Nat.add(r, e), km), e, d, r)),
        Pair.snd(Nat, Nat, Nat.divmod.go(km, e, 1n+d, r)), r,
        Equal.cong(Nat & Nat, Nat, z => Pair.snd(Nat, Nat, z), Nat.divmod.go(1n+Nat.add(Nat.add(r, e), km), e, d, r),
          Nat.divmod.go(km, e, 1n+d, r),
          Equal.trans(Nat & Nat, Nat.divmod.go(1n+Nat.add(Nat.add(r, e), km), e, d, r),
            Nat.divmod.go(Nat.add(e, 1n+Nat.add(r, km)), e, d, r), Nat.divmod.go(km, e, 1n+d, r),
            Equal.cong(Nat, Nat & Nat, z => Nat.divmod.go(z, e, d, r), 1n+Nat.add(Nat.add(r, e), km),
              Nat.add(e, 1n+Nat.add(r, km)), mod_shift(r, e, km)),
            Equal.trans(Nat & Nat, Nat.divmod.go(Nat.add(e, 1n+Nat.add(r, km)), e, d, r),
              Nat.divmod.go(Nat.add(e, 1n+Nat.add(r, km)), Nat.add(e, 0n), d, r), Nat.divmod.go(km, e, 1n+d, r),
              Equal.cong(Nat, Nat & Nat, z => Nat.divmod.go(Nat.add(e, 1n+Nat.add(r, km)), z, d, r), e,
                Nat.add(e, 0n), Equal.sym(Nat, Nat.add(e, 0n), e, add_zero_r(e))),
              Equal.trans(Nat & Nat, Nat.divmod.go(Nat.add(e, 1n+Nat.add(r, km)), Nat.add(e, 0n), d, r),
                Nat.divmod.go(Nat.add(r, km), Nat.add(e, r), 1n+d, 0n), Nat.divmod.go(km, e, 1n+d, r),
                go_skip(e, 1n+Nat.add(r, km), 0n, d, r),
                Equal.trans(Nat & Nat, Nat.divmod.go(Nat.add(r, km), Nat.add(e, r), 1n+d, 0n),
                  Nat.divmod.go(Nat.add(r, km), Nat.add(r, e), 1n+d, 0n), Nat.divmod.go(km, e, 1n+d, r),
                  Equal.cong(Nat, Nat & Nat, z => Nat.divmod.go(Nat.add(r, km), z, 1n+d, 0n), Nat.add(e, r),
                    Nat.add(r, e), add_comm(e, r)),
                  Equal.trans(Nat & Nat, Nat.divmod.go(Nat.add(r, km), Nat.add(r, e), 1n+d, 0n),
                    Nat.divmod.go(km, e, 1n+d, Nat.add(r, 0n)), Nat.divmod.go(km, e, 1n+d, r),
                    go_skip(r, km, e, 1n+d, 0n),
                    Equal.cong(Nat, Nat & Nat, z => Nat.divmod.go(km, e, 1n+d, z), Nat.add(r, 0n), r,
                      add_zero_r(r)))))))),
        go_cycles(j, r, e, 1n+d))

# r + k m, with r below m = 1 + r + e, leaves r.
law mod_wrap:
  for +r: Nat
  for +e: Nat
  for +k: Nat
  {Nat.mod(Nat.add(r, Nat.mul(k, 1n+Nat.add(r, e))), 1n+Nat.add(r, e)) == r : Nat}

def mod_wrap(r, e, k):
  +km = Nat.mul(k, 1n+Nat.add(r, e))
  Equal.trans(Nat, Pair.snd(Nat, Nat, Nat.divmod.go(Nat.add(r, km), Nat.add(r, e), 0n, 0n)),
    Pair.snd(Nat, Nat, Nat.divmod.go(km, e, 0n, r)), r,
    Equal.cong(Nat & Nat, Nat, z => Pair.snd(Nat, Nat, z), Nat.divmod.go(Nat.add(r, km), Nat.add(r, e), 0n, 0n),
      Nat.divmod.go(km, e, 0n, r),
      Equal.trans(Nat & Nat, Nat.divmod.go(Nat.add(r, km), Nat.add(r, e), 0n, 0n),
        Nat.divmod.go(km, e, 0n, Nat.add(r, 0n)), Nat.divmod.go(km, e, 0n, r),
        go_skip(r, km, e, 0n, 0n),
        Equal.cong(Nat, Nat & Nat, z => Nat.divmod.go(km, e, 0n, z), Nat.add(r, 0n), r, add_zero_r(r)))),
    go_cycles(k, r, e, 0n))

# The law: the halves of W64.add are the three U32 adds. cu, the bit of
# "low sum below al", is the carry of the low add into the high half (its
# weight is x); k counts the carries out of the two high adds (their
# weight is x^2). halves gives: the value of the sum plus k x^2 is the sum
# of the values. The value of the sum is below x^2 (w64_bound), so it is
# the remainder (mod_wrap).
def Laws.add_nat(x, hx, a, b):
  match a b:
    case W.W64{+ah, +al} W.W64{+bh, +bl}:
      +lo = U32.add(al, bl)
      +hs = U32.add(ah, bh)
      +cu = Bool.to_u32(U32.is_lt(lo, al))
      +hi = U32.add(hs, cu)
      +kc = carry32(al, bl)
      +k1 = carry32(ah, bh)
      +k2 = carry32(hs, cu)
      +k = Nat.add(bit(k2), bit(k1))
      +r = Nat.add(Nat.mul(U32.to_nat(hi), x), U32.to_nat(lo))
      +sa = Nat.add(Nat.mul(U32.to_nat(ah), x), U32.to_nat(al))
      +sb = Nat.add(Nat.mul(U32.to_nat(bh), x), U32.to_nat(bl))
      +e = Nat.add(U32.to_nat(U32.not(lo)), Nat.mul(U32.to_nat(U32.not(hi)), x))
      +ncu = Equal.trans(Nat, U32.to_nat(cu), U32.to_nat(Bool.to_u32(kc)), bit(kc),
        Equal.cong(Bool, Nat, w => U32.to_nat(Bool.to_u32(w)), U32.is_lt(lo, al), kc, u32_lt(al, bl)),
        u32_bit(kc))
      +f4 = Equal.trans(Nat, Nat.add(U32.to_nat(hi), ovr(k2, x)),
        Nat.add(U32.to_nat(hs), U32.to_nat(cu)), Nat.add(U32.to_nat(hs), bit(kc)),
        u32_add(x, hx, hs, cu),
        Equal.cong(Nat, Nat, w => Nat.add(U32.to_nat(hs), w), U32.to_nat(cu), bit(kc), ncu))
      +sum = halves(U32.to_nat(hi), U32.to_nat(lo), U32.to_nat(hs), U32.to_nat(ah),
        U32.to_nat(al), U32.to_nat(bh), U32.to_nat(bl), x, kc, k1, k2,
        u32_add(x, hx, al, bl), u32_add(x, hx, ah, bh), f4)
      +em = Equal.trans(Nat, Nat.mul(x, x), Nat.add(r, 1n+e), 1n+Nat.add(r, e),
        Equal.sym(Nat, Nat.add(r, 1n+e), Nat.mul(x, x),
          w64_bound(U32.to_nat(hi), U32.to_nat(lo), U32.to_nat(U32.not(hi)), U32.to_nat(U32.not(lo)), x,
            u32_bound(x, hx, hi), u32_bound(x, hx, lo))),
        add_succ_r(r, e))
      Equal.trans(Nat, r, Nat.mod(Nat.add(r, Nat.mul(k, 1n+Nat.add(r, e))), 1n+Nat.add(r, e)),
        Nat.mod(Nat.add(sa, sb), Nat.mul(x, x)),
        Equal.sym(Nat, Nat.mod(Nat.add(r, Nat.mul(k, 1n+Nat.add(r, e))), 1n+Nat.add(r, e)), r, mod_wrap(r, e, k)),
        Equal.trans(Nat, Nat.mod(Nat.add(r, Nat.mul(k, 1n+Nat.add(r, e))), 1n+Nat.add(r, e)),
          Nat.mod(Nat.add(r, Nat.mul(k, Nat.mul(x, x))), Nat.mul(x, x)), Nat.mod(Nat.add(sa, sb), Nat.mul(x, x)),
          Equal.cong(Nat, Nat, w => Nat.mod(Nat.add(r, Nat.mul(k, w)), w), 1n+Nat.add(r, e), Nat.mul(x, x),
            Equal.sym(Nat, Nat.mul(x, x), 1n+Nat.add(r, e), em)),
          Equal.cong(Nat, Nat, w => Nat.mod(w, Nat.mul(x, x)), Nat.add(r, Nat.mul(k, Nat.mul(x, x))),
            Nat.add(sa, sb), sum)))
