# Spike #66: 64-bit integers on two U32 halves.
#
# W64 is unsigned, I64 is the signed view of the same bits (two's
# complement). add, sub and mul give the same bits for both; only compare,
# divide and print differ. This file has no main: bench.bend times it and
# PROOF.bend proves the law of add.

import Base

type W64 is Data:
  W64{hi: U32, lo: U32}

type I64 is Data:
  I64{hi: U32, lo: U32}

def I64.of(w: W64) -> I64:
  match w:
    case W64{h, l}:
      I64{h, l}

def I64.bits(x: I64) -> W64:
  match x:
    case I64{h, l}:
      W64{h, l}

def W64.is_zero(w: W64) -> Bool:
  match w:
    case W64{h, l}:
      U32.is_eq((h .|. l : U32), 0)

def W64.xor(a: W64, b: W64) -> W64:
  match a b:
    case W64{ah, al} W64{bh, bl}:
      W64{(ah .^. bh : U32), (al .^. bl : U32)}

# Add: the carry of the low half is "the sum is below an operand".
def W64.add(a: W64, b: W64) -> W64:
  match a b:
    case W64{ah, +al} W64{bh, bl}:
      +lo = (al + bl : U32)
      W64{((ah + bh : U32) + Bool.to_u32(U32.is_lt(lo, al)) : U32), lo}

# Subtract: the borrow of the low half is "al is below bl".
def W64.sub(a: W64, b: W64) -> W64:
  match a b:
    case W64{ah, +al} W64{bh, +bl}:
      W64{((ah - bh : U32) - Bool.to_u32(U32.is_lt(al, bl)) : U32), (al - bl : U32)}

# The full 64-bit product of two U32, on 16-bit limbs.
def W64.mul32(+x: U32, +y: U32) -> W64:
  +x0 = (x .&. 65535 : U32)
  +x1 = (x >> 16n : U32)
  +y0 = (y .&. 65535 : U32)
  +y1 = (y >> 16n : U32)
  +p00 = (x0 * y0 : U32)
  +p01 = (x0 * y1 : U32)
  +p10 = (x1 * y0 : U32)
  +mid = ((p00 >> 16n : U32) + ((p01 .&. 65535 : U32) + (p10 .&. 65535 : U32) : U32) : U32)
  W64{((x1 * y1 : U32) + ((p01 >> 16n : U32) + ((p10 >> 16n : U32) + (mid >> 16n : U32) : U32) : U32) : U32),
    ((mid << 16n : U32) .|. (p00 .&. 65535 : U32) : U32)}

def W64.mul.fin(p: W64, +ah: U32, +al: U32, +bh: U32, +bl: U32) -> W64:
  match p:
    case W64{h, l}:
      W64{(h + ((al * bh : U32) + (ah * bl : U32) : U32) : U32), l}

# Multiply: the low 64 bits of the product. The cross terms need only
# their low 32 bits, which the native U32 multiply gives.
def W64.mul(a: W64, b: W64) -> W64:
  match a b:
    case W64{+ah, +al} W64{+bh, +bl}:
      W64.mul.fin(W64.mul32(al, bl), ah, al, bh, bl)

# The first form, kept to measure it (bench op cmpb): a match on the
# compare of the high halves.
def Cmp.then(h: Cmp, l: Cmp) -> Cmp:
  match h:
    case LT{}:
      LT{}
    case EQ{}:
      l
    case GT{}:
      GT{}

def W64.cmp.branch(a: W64, b: W64) -> Cmp:
  match a b:
    case W64{ah, al} W64{bh, bl}:
      Cmp.then(U32.cmp(ah, bh), U32.cmp(al, bl))

# Compare: the high halves decide, the low halves break a tie. Pick the
# pair of halves first, then compare once: a branch on the high result
# mispredicts on random data and costs 9 times the native compare.
def Cmp.code(c: Cmp) -> U32:
  match c:
    case LT{}:
      0
    case EQ{}:
      1
    case GT{}:
      2

def W64.cmp.go(+tie: Bool, +ah: U32, +al: U32, +bh: U32, +bl: U32) -> Cmp:
  U32.cmp(Bool.pick(U32, tie, al, ah), Bool.pick(U32, tie, bl, bh))

def W64.cmp(a: W64, b: W64) -> Cmp:
  match a b:
    case W64{+ah, al} W64{+bh, bl}:
      W64.cmp.go(U32.is_eq(ah, bh), ah, al, bh, bl)

# Signed compare: flip the sign bits, then compare unsigned.
def I64.cmp(a: I64, b: I64) -> Cmp:
  match a b:
    case I64{ah, al} I64{bh, bl}:
      W64.cmp(W64{(ah .^. 2147483648 : U32), al}, W64{(bh .^. 2147483648 : U32), bl})

def I64.neg(x: I64) -> I64:
  match x:
    case I64{h, l}:
      I64.of(W64.sub(W64{0, 0}, W64{h, l}))

def I64.is_neg(x: I64) -> Bool:
  match x:
    case I64{h, l}:
      U32.is_ge(h, 2147483648)

# Shift right by s in 0..63.
def W64.shr.go(big: Bool, +h: U32, +l: U32, +s: U32) -> W64:
  match big:
    case True{}:
      W64{0, (h >> U32.to_nat((s - 32 : U32)) : U32)}
    case False{}:
      W64{(h >> U32.to_nat(s) : U32),
        ((l >> U32.to_nat(s) : U32) .|. (h << U32.to_nat((32 - s : U32)) : U32) : U32)}

def W64.shr(w: W64, +s: U32) -> W64:
  match w:
    case W64{+h, +l}:
      W64.shr.go(U32.is_ge(s, 32), h, l, s)

# Divide.
def U32.nlz.bits(f: F32) -> U32:
  match f:
    case F32{w}:
      U32{w}

# The leading zeros of x > 0, from the exponent of the F32 of x. x & ~(x >>
# 1) keeps the top bit and clears the one below it, so the rounding to 24
# bits cannot carry into the next power of two (bench_c nlzcheck tests
# every x > 0). A binary search with five selects made div about 1.2 times
# slower.
def U32.nlz(+x: U32) -> U32:
  (158 - (U32.nlz.bits(U32.to_f32((x .&. U32.not((x >> 1n : U32)) : U32))) >> 23n : U32) : U32)

type DL is Data:
  DL{q: U32, r: U32}

def DL.q(d: DL) -> U32:
  match d:
    case DL{q, r}:
      q

# Hacker's Delight divlu: (u1 * 2^32 + u0) / v with u1 < v, on 16-bit
# digits. adj is its correction loop, which runs at most two times.
def divlu.cond(+q: U32, +rhat: U32, +vn0: U32, +un: U32) -> Bool:
  U32.is_ge(q, 65536) || U32.is_gt((q * vn0 : U32), ((rhat << 16n : U32) + un : U32))

def divlu.adj(+q: U32, +rhat: U32, +vn1: U32, +vn0: U32, +un: U32) -> U32:
  +c1 = Bool.to_u32(divlu.cond(q, rhat, vn0, un))
  +q1 = (q - c1 : U32)
  +r1 = (rhat + (c1 * vn1 : U32) : U32)
  (q1 - Bool.to_u32(U32.is_eq(c1, 1) && U32.is_lt(r1, 65536) && divlu.cond(q1, r1, vn0, un)) : U32)

def divlu.lo(+un21: U32, +q1: U32, +v: U32, +sn: Nat, +vn1: U32, +vn0: U32, +un0: U32) -> DL:
  +q0h = (un21 / vn1 : U32)
  +q0 = divlu.adj(q0h, (un21 - (q0h * vn1 : U32) : U32), vn1, vn0, un0)
  DL{((q1 << 16n : U32) .|. q0 : U32),
    ((((un21 << 16n : U32) + un0 : U32) - (q0 * v : U32) : U32) >> sn : U32)}

def divlu.go(+un32: U32, +un10: U32, +v: U32, +sn: Nat) -> DL:
  +vn1 = (v >> 16n : U32)
  +vn0 = (v .&. 65535 : U32)
  +un1 = (un10 >> 16n : U32)
  +q1h = (un32 / vn1 : U32)
  +q1 = divlu.adj(q1h, (un32 - (q1h * vn1 : U32) : U32), vn1, vn0, un1)
  divlu.lo((((un32 << 16n : U32) + un1 : U32) - (q1 * v : U32) : U32), q1, v, sn, vn1, vn0,
    (un10 .&. 65535 : U32))

def divlu(+u1: U32, +u0: U32, +v: U32) -> DL:
  +s = U32.nlz(v)
  +sn = U32.to_nat(s)
  divlu.go(((u1 << sn : U32) .|. (u0 >> U32.to_nat((32 - s : U32)) : U32) : U32), (u0 << sn : U32),
    (v << sn : U32), sn)

type DM is Data:
  DM{q: W64, r: W64}

def DM.q(d: DM) -> W64:
  match d:
    case DM{q, r}:
      q

def DM.r(d: DM) -> W64:
  match d:
    case DM{q, r}:
      r

# The divisor fits in 32 bits.
def W64.divmod.mid(qh: U32, d: DL) -> DM:
  match d:
    case DL{q, r}:
      DM{W64{qh, q}, W64{0, r}}

def W64.divmod.lo3(top: Bool, +uh: U32, +ul: U32, +vl: U32) -> DM:
  match top:
    case True{}:
      DM{W64{0, (ul / vl : U32)}, W64{0, (ul % vl : U32)}}
    case False{}:
      +qh = (uh / vl : U32)
      W64.divmod.mid(qh, divlu((uh - (qh * vl : U32) : U32), ul, vl))

def W64.divmod.lo(zero: Bool, +uh: U32, +ul: U32, +vl: U32) -> DM:
  match zero:
    case True{}:
      DM{W64{0, 0}, W64{uh, ul}}
    case False{}:
      W64.divmod.lo3(U32.is_eq(uh, 0), uh, ul, vl)

# The divisor has 33 bits or more (Hacker's Delight divdu): the quotient
# fits in 32 bits; an estimate from the top 32 bits of the divisor is
# exact or one too small.
def W64.divmod.fix(+q0: U32, +r: W64, +v: W64) -> DM:
  match v:
    case W64{+vh, +vl}:
      +m = (0 - Bool.to_u32(Cmp.is_ge(W64.cmp(r, W64{vh, vl}))) : U32)
      DM{W64{0, (q0 - m : U32)}, W64.sub(r, W64{(vh .&. m : U32), (vl .&. m : U32)})}

def W64.divmod.hi(+uh: U32, +ul: U32, +vh: U32, +vl: U32) -> DM:
  +n = U32.nlz(vh)
  +nn = U32.to_nat(n)
  +rn = U32.to_nat((32 - n : U32))
  # The top 32 bits of v << n are normalized already: divlu.go, no nlz.
  +q1 = DL.q(divlu.go((uh >> 1n : U32), ((ul >> 1n : U32) .|. (uh << 31n : U32) : U32),
    ((vh << nn : U32) .|. (vl >> rn : U32) : U32), 0n))
  +q0a = (((q1 >> rn : U32) << 1n : U32) .|. ((q1 << nn : U32) >> 31n : U32) : U32)
  +q0 = (q0a - Bool.to_u32(U32.is_ne(q0a, 0)) : U32)
  W64.divmod.fix(q0, W64.sub(W64{uh, ul}, W64.mul.fin(W64.mul32(q0, vl), 0, q0, vh, vl)), W64{vh, vl})

def W64.divmod.go(small: Bool, +uh: U32, +ul: U32, +vh: U32, +vl: U32) -> DM:
  match small:
    case True{}:
      W64.divmod.lo(U32.is_eq(vl, 0), uh, ul, vl)
    case False{}:
      W64.divmod.hi(uh, ul, vh, vl)

# Unsigned divide and remainder. A zero divisor gives quotient 0 and
# remainder a, as U32.div and U32.mod do.
def W64.divmod(a: W64, b: W64) -> DM:
  match a b:
    case W64{+uh, +ul} W64{+vh, +vl}:
      W64.divmod.go(U32.is_eq(vh, 0), uh, ul, vh, vl)

# xxHash64 of one 64-bit value (8 bytes, little-endian), seed 0.
def Xxh.p1() -> W64:
  W64{2654435761, 2246822535}

def Xxh.p2() -> W64:
  W64{3266489917, 668265295}

def Xxh.p3() -> W64:
  W64{374761393, 2654435833}

def Xxh.p4() -> W64:
  W64{2246822519, 3266489955}

def W64.rotl31(w: W64) -> W64:
  match w:
    case W64{+h, +l}:
      W64{((h << 31n : U32) .|. (l >> 1n : U32) : U32), ((l << 31n : U32) .|. (h >> 1n : U32) : U32)}

def W64.rotl27(w: W64) -> W64:
  match w:
    case W64{+h, +l}:
      W64{((h << 27n : U32) .|. (l >> 5n : U32) : U32), ((l << 27n : U32) .|. (h >> 5n : U32) : U32)}

def Xxh.av33(w: W64) -> W64:
  match w:
    case W64{+h, l}:
      W64{h, (l .^. (h >> 1n : U32) : U32)}

def Xxh.av29(w: W64) -> W64:
  match w:
    case W64{+h, +l}:
      W64{(h .^. (h >> 29n : U32) : U32), (l .^. ((l >> 29n : U32) .|. (h << 3n : U32) : U32) : U32)}

def Xxh.av32(w: W64) -> W64:
  match w:
    case W64{+h, l}:
      W64{h, (l .^. h : U32)}

def W64.xxh64(v: W64) -> W64:
  +k1 = W64.mul(W64.rotl31(W64.mul(v, Xxh.p2())), Xxh.p1())
  +h = W64.add(W64.mul(W64.rotl27(W64.xor(W64{668265263, 374761421}, k1)), Xxh.p1()), Xxh.p4())
  Xxh.av32(W64.mul(Xxh.av29(W64.mul(Xxh.av33(h), Xxh.p2())), Xxh.p3()))

# Print. The text is 20 decimal digits, zero-padded on the left, packed
# little-endian 4 to a U32 (w0 has the first 4 characters), and the count
# of digits that a plain print keeps (the last len characters).
type Txt is Data:
  Txt{w0: U32, w1: U32, w2: U32, w3: U32, w4: U32, len: U32}

type DR is Data:
  DR{q: W64, r: U32}

# Divide by 10000 on four 16-bit limbs: each partial value stays below
# 10000 * 2^16.
def W64.div10k.go(+h: U32, +l: U32) -> DR:
  +l3 = (h >> 16n : U32)
  +q3 = (l3 / 10000 : U32)
  +c2 = (((l3 - (q3 * 10000 : U32) : U32) << 16n : U32) .|. (h .&. 65535 : U32) : U32)
  +q2 = (c2 / 10000 : U32)
  +c1 = (((c2 - (q2 * 10000 : U32) : U32) << 16n : U32) .|. (l >> 16n : U32) : U32)
  +q1 = (c1 / 10000 : U32)
  +c0 = (((c1 - (q1 * 10000 : U32) : U32) << 16n : U32) .|. (l .&. 65535 : U32) : U32)
  +q0 = (c0 / 10000 : U32)
  DR{W64{((q3 << 16n : U32) .|. q2 : U32), ((q1 << 16n : U32) .|. q0 : U32)},
    (c0 - (q0 * 10000 : U32) : U32)}

def W64.div10k.sel(z: Bool, +h: U32, +l: U32) -> DR:
  match z:
    case True{}:
      DR{W64{0, (l / 10000 : U32)}, (l % 10000 : U32)}
    case False{}:
      W64.div10k.go(h, l)

def W64.div10k(w: W64) -> DR:
  match w:
    case W64{+h, +l}:
      W64.div10k.sel(U32.is_eq(h, 0), h, l)

# The 4 characters of c < 10000, zero-padded.
def Txt.word(+c: U32) -> U32:
  +d0 = (c / 1000 : U32)
  +r0 = (c - (d0 * 1000 : U32) : U32)
  +d1 = (r0 / 100 : U32)
  +r1 = (r0 - (d1 * 100 : U32) : U32)
  +d2 = (r1 / 10 : U32)
  (808464432 + (d0 + ((d1 << 8n : U32) + ((d2 << 16n : U32) + ((r1 - (d2 * 10 : U32) : U32) << 24n : U32) : U32) : U32) : U32) : U32)

def Txt.digits(+c: U32) -> U32:
  (1 + (Bool.to_u32(U32.is_ge(c, 10)) + (Bool.to_u32(U32.is_ge(c, 100)) + Bool.to_u32(U32.is_ge(c, 1000)) : U32) : U32) : U32)

def Txt.fin(c4: U32, c3: U32, c2: U32, c1: U32, c0: U32, len: U32) -> Txt:
  Txt{Txt.word(c4), Txt.word(c3), Txt.word(c2), Txt.word(c1), Txt.word(c0), len}

# A value above 10^16 leaves a top chunk below 1845.
def Txt.s4(v: W64, c3: U32, c2: U32, c1: U32, c0: U32) -> Txt:
  match v:
    case W64{h, +l}:
      Txt.fin(l, c3, c2, c1, c0, (16 + Txt.digits(l) : U32))

def Txt.s3.sel(z: Bool, q: W64, +r: U32, c2: U32, c1: U32, c0: U32) -> Txt:
  match z:
    case True{}:
      Txt.fin(0, r, c2, c1, c0, (12 + Txt.digits(r) : U32))
    case False{}:
      Txt.s4(q, r, c2, c1, c0)

def Txt.s3(d: DR, c2: U32, c1: U32, c0: U32) -> Txt:
  match d:
    case DR{+q, r}:
      Txt.s3.sel(W64.is_zero(q), q, r, c2, c1, c0)

def Txt.s2.sel(z: Bool, q: W64, +r: U32, c1: U32, c0: U32) -> Txt:
  match z:
    case True{}:
      Txt.fin(0, 0, r, c1, c0, (8 + Txt.digits(r) : U32))
    case False{}:
      Txt.s3(W64.div10k(q), r, c1, c0)

def Txt.s2(d: DR, c1: U32, c0: U32) -> Txt:
  match d:
    case DR{+q, r}:
      Txt.s2.sel(W64.is_zero(q), q, r, c1, c0)

def Txt.s1.sel(z: Bool, q: W64, +r: U32, c0: U32) -> Txt:
  match z:
    case True{}:
      Txt.fin(0, 0, 0, r, c0, (4 + Txt.digits(r) : U32))
    case False{}:
      Txt.s2(W64.div10k(q), r, c0)

def Txt.s1(d: DR, c0: U32) -> Txt:
  match d:
    case DR{+q, r}:
      Txt.s1.sel(W64.is_zero(q), q, r, c0)

def Txt.s0.sel(z: Bool, q: W64, +r: U32) -> Txt:
  match z:
    case True{}:
      Txt.fin(0, 0, 0, 0, r, Txt.digits(r))
    case False{}:
      Txt.s1(W64.div10k(q), r)

def Txt.s0(d: DR) -> Txt:
  match d:
    case DR{+q, r}:
      Txt.s0.sel(W64.is_zero(q), q, r)

def W64.txt(v: W64) -> Txt:
  Txt.s0(W64.div10k(v))

def Txt.chars(+w: U32, rest: String) -> String:
  SCon{Char.from_u32((w .&. 255 : U32)), SCon{Char.from_u32(((w >> 8n : U32) .&. 255 : U32)),
    SCon{Char.from_u32(((w >> 16n : U32) .&. 255 : U32)), SCon{Char.from_u32((w >> 24n : U32)), rest}}}}

def Txt.show(t: Txt) -> String:
  match t:
    case Txt{w0, w1, w2, w3, w4, len}:
      String.drop(Txt.chars(w0, Txt.chars(w1, Txt.chars(w2, Txt.chars(w3, Txt.chars(w4, ""))))),
        U32.to_nat((20 - len : U32)))

def W64.show(v: W64) -> String:
  Txt.show(W64.txt(v))

def I64.show.sel(neg: Bool, +x: I64) -> String:
  match neg:
    case True{}:
      "-" ++ W64.show(I64.bits(I64.neg(x)))
    case False{}:
      W64.show(I64.bits(x))

def I64.show(+x: I64) -> String:
  I64.show.sel(I64.is_neg(x), x)

# Parse. ok is 1 while every character is a digit and the value fits.
type PS is Data:
  PS{ok: U32, hi: U32, lo: U32}

# v * 10 + d: the low half on 16-bit limbs, the high half natively.
def Parse.digit(st: PS, +d: U32) -> PS:
  match st:
    case PS{ok, +hi, +lo}:
      +t0 = (((lo .&. 65535 : U32) * 10 : U32) + d : U32)
      +t1 = (((lo >> 16n : U32) * 10 : U32) + (t0 >> 16n : U32) : U32)
      +h10 = (hi * 10 : U32)
      +nh = (h10 + (t1 >> 16n : U32) : U32)
      +bad = U32.is_gt(hi, 429496729) || U32.is_lt(nh, h10) || U32.is_gt(d, 9)
      PS{(ok .&. (1 - Bool.to_u32(bad) : U32) : U32), nh,
        ((t1 << 16n : U32) .|. (t0 .&. 65535 : U32) : U32)}

def Parse.string(s: String, st: PS) -> PS:
  match s:
    case SNil{}:
      st
    case SCon{c, t}:
      Parse.string(t, Parse.digit(st, (Char.to_u32(c) - 48 : U32)))

# The value of a decimal text, or None when it is empty, has a non-digit
# or does not fit in 64 bits.
def PS.value(ok: Bool, +st: PS) -> Maybe<&2, W64>:
  match ok:
    case True{}:
      match st:
        case PS{k, h, l}:
          Some{W64{h, l}}
    case False{}:
      None{}

def PS.ok(st: PS) -> Bool:
  match st:
    case PS{k, h, l}:
      U32.is_eq(k, 1)

def W64.read(+s: String) -> Maybe<&2, W64>:
  +st = Parse.string(s, PS{Bool.to_u32(Bool.not(String.is_empty(s))), 0, 0})
  PS.value(PS.ok(st), st)
