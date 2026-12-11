# Spike #66: the speed of 64-bit integers on two U32 halves.
#
#   bend bench.bend -o bench
#   ./bench <op> [cols|pairs] [log2 n]      # default: cols, 24
#   ./bench selftest
#
# op: add sub mul div rem div32 div64 cmpu cmps cmpb hash print parse, and
# the native U32
# baselines u32add u32mul u32cmp. The program fills packed Array<U32> with
# n pseudo-random pairs (xorshift32), then runs the op over them and folds
# each result into a checksum. It prints the fill time, the time of the
# loop alone and the checksum; bench.c runs the same loop on uint64_t and
# must print the same checksum.
#
# Layouts: cols keeps four arrays (a.hi, a.lo, b.hi, b.lo); pairs keeps
# two arrays of interleaved (hi, lo) pairs (a and b).

import Base
import ./w64.bend as W

# The checksum: two chains acc = rotl(acc, 5) ^ x, one for the high words
# and one for the low words.
type Acc is Data:
  Acc{h: U32, l: U32}

def mix(+a: U32, x: U32) -> U32:
  (((a << 5n : U32) .|. (a >> 27n : U32) : U32) .^. x : U32)

def Acc.w64(acc: Acc, w: W.W64) -> Acc:
  match acc w:
    case Acc{h, l} W.W64{x, y}:
      Acc{mix(h, x), mix(l, y)}

def Acc.u32(acc: Acc, x: U32) -> Acc:
  match acc:
    case Acc{h, l}:
      Acc{mix(h, x), l}

def Acc.txt(acc: Acc, t: W.Txt) -> Acc:
  match acc t:
    case Acc{h, l} W.Txt{w0, w1, w2, w3, w4, len}:
      Acc{mix(mix(mix(h, w0), w2), w4), mix(mix(mix(l, w1), w3), len)}

def Acc.ps(acc: Acc, st: W.PS) -> Acc:
  match acc st:
    case Acc{h, l} W.PS{ok, hi, lo}:
      Acc{mix(h, hi), mix(l, (lo + (1 - ok : U32) : U32))}

# The ops, each folded into the checksum.
def Step.add(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.w64(acc, W.W64.add(a, b))

def Step.sub(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.w64(acc, W.W64.sub(a, b))

def Step.mul(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.w64(acc, W.W64.mul(a, b))

def Step.div(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.w64(acc, W.DM.q(W.W64.divmod(a, b)))

def Step.rem(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.w64(acc, W.DM.r(W.W64.divmod(a, b)))

def Step.cmpu(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.u32(acc, W.Cmp.code(W.W64.cmp(a, b)))

def Step.cmpb(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.u32(acc, W.Cmp.code(W.W64.cmp.branch(a, b)))

def Step.cmps(a: W.W64, b: W.W64, acc: Acc) -> Acc:
  Acc.u32(acc, W.Cmp.code(W.I64.cmp(W.I64.of(a), W.I64.of(b))))

# Ops on two U32 columns: the native baselines (a.lo, b.lo) and the unary
# ops (a.hi, a.lo).
def Step.u32add(x: U32, y: U32, acc: Acc) -> Acc:
  Acc.u32(acc, (x + y : U32))

def Step.u32mul(x: U32, y: U32, acc: Acc) -> Acc:
  Acc.u32(acc, (x * y : U32))

def Step.u32cmp(x: U32, y: U32, acc: Acc) -> Acc:
  Acc.u32(acc, W.Cmp.code(U32.cmp(x, y)))

def Step.hash(h: U32, l: U32, acc: Acc) -> Acc:
  Acc.w64(acc, W.W64.xxh64(W.W64{h, l}))

def Step.print(h: U32, l: U32, acc: Acc) -> Acc:
  Acc.txt(acc, W.W64.txt(W.W64{h, l}))

# The data: xorshift32, four words per pair, shaped for some ops.
def xs(+x: U32) -> U32:
  +a = (x .^. (x << 13n : U32) : U32)
  +b = (a .^. (a >> 17n : U32) : U32)
  (b .^. (b << 5n : U32) : U32)

type Q4 is Data:
  Q4{ah: U32, al: U32, bh: U32, bl: U32, s: U32}

def Gen(+s0: U32) -> Q4:
  +s1 = xs(s0)
  +s2 = xs(s1)
  +s3 = xs(s2)
  +s4 = xs(s3)
  Q4{s1, s2, s3, s4, s4}

def Shape.div.fin(ah: U32, al: U32, w: W.W64, s: U32) -> Q4:
  match w:
    case W.W64{h, l}:
      Q4{ah, al, h, (l .|. 1 : U32), s}

def Shape.txt.fin(w: W.W64, bh: U32, bl: U32, s: U32) -> Q4:
  match w:
    case W.W64{h, l}:
      Q4{h, l, bh, bl, s}

def Shape.div64.fin(ah: U32, al: U32, w: W.W64, s: U32) -> Q4:
  match w:
    case W.W64{h, l}:
      Q4{ah, al, (h .|. 1 : U32), l, s}

# 0: as drawn. 1 (div, rem): b >> (b.lo & 63), then | 1. 2 (compare):
# b.hi = a.hi when b.lo & 3 == 0, and b.lo = a.lo when b.lo & 15 == 0.
# 3 (print, parse): a >> (b.lo & 63). 4 (div32): b = (b.lo >> (b.hi & 31))
# | 1, below 2^32. 5 (div64): b >> (b.lo & 31), then b.hi | 1, at least
# 2^32.
def Shape(mode: Nat, q: Q4) -> Q4:
  match mode q:
    case 0n Q4{ah, al, bh, bl, s}:
      Q4{ah, al, bh, bl, s}
    case 1n Q4{ah, al, bh, +bl, s}:
      Shape.div.fin(ah, al, W.W64.shr(W.W64{bh, bl}, (bl .&. 63 : U32)), s)
    case 2n Q4{+ah, +al, bh, +bl, s}:
      Q4{ah, al, Bool.pick(U32, U32.is_eq((bl .&. 3 : U32), 0), ah, bh),
        Bool.pick(U32, U32.is_eq((bl .&. 15 : U32), 0), al, bl), s}
    case 3n Q4{ah, al, bh, +bl, s}:
      Shape.txt.fin(W.W64.shr(W.W64{ah, al}, (bl .&. 63 : U32)), bh, bl, s)
    case 4n Q4{ah, al, bh, bl, s}:
      Q4{ah, al, 0, ((bl >> U32.to_nat((bh .&. 31 : U32)) : U32) .|. 1 : U32), s}
    case 5n+p Q4{ah, al, bh, +bl, s}:
      Shape.div64.fin(ah, al, W.W64.shr(W.W64{bh, bl}, (bl .&. 31 : U32)), s)

def seed() -> U32:
  2463534242

type A4 is Type:
  A4{x1: Array<U32>, x2: Array<U32>, x3: Array<U32>, x4: Array<U32>}

type A2 is Type:
  A2{x1: Array<U32>, x2: Array<U32>}

def Fill.cols(n: Nat, w: A4, q: Q4, +i: U32, +mode: Nat) -> A4:
  match n:
    case 0n:
      w
    case 1n+p:
      match w q:
        case A4{x1, x2, x3, x4} Q4{ah, al, bh, bl, +s}:
          x1[i] <- ah
          x2[i] <- al
          x3[i] <- bh
          x4[i] <- bl
          Fill.cols(p, A4{x1, x2, x3, x4}, Shape(mode, Gen(s)), (i + 1 : U32), mode)

def Fill.pairs(n: Nat, w: A2, q: Q4, +i: U32, +mode: Nat) -> A2:
  match n:
    case 0n:
      w
    case 1n+p:
      match w q:
        case A2{x1, x2} Q4{ah, al, bh, bl, +s}:
          +j = (i * 2 : U32)
          x1[j] <- ah
          x1[(j + 1 : U32)] <- al
          x2[j] <- bh
          x2[(j + 1 : U32)] <- bl
          Fill.pairs(p, A2{x1, x2}, Shape(mode, Gen(s)), (i + 1 : U32), mode)

def Fill.text.put(x: Array<U32>, t: W.Txt, +b: U32) -> Array<U32>:
  match t:
    case W.Txt{w0, w1, w2, w3, w4, len}:
      x[b] <- w0
      x[(b + 1 : U32)] <- w1
      x[(b + 2 : U32)] <- w2
      x[(b + 3 : U32)] <- w3
      x[(b + 4 : U32)] <- w4
      x[(b + 5 : U32)] <- len
      x

# The text of each a (shaped by mode 3) in 8 slots: 5 words and the length.
def Fill.text(n: Nat, x: Array<U32>, q: Q4, +i: U32) -> Array<U32>:
  match n:
    case 0n:
      x
    case 1n+p:
      match q:
        case Q4{ah, al, bh, bl, +s}:
          Fill.text(p, Fill.text.put(x, W.W64.txt(W.W64{ah, al}), (i * 8 : U32)), Shape(3n, Gen(s)),
            (i + 1 : U32))

# The loops. Each one takes the words of pair i already read (q), and reads
# pair i + 1 before it calls itself.
type C4 is Type:
  C4{x1: Array<U32>, x2: Array<U32>, x3: Array<U32>, x4: Array<U32>,
    ah: U32, al: U32, bh: U32, bl: U32}

def rd4.d(r: Array<U32> & U32, x1: Array<U32>, x2: Array<U32>, x3: Array<U32>, ah: U32,
  al: U32, bh: U32) -> C4:
  (x4, bl) = r
  C4{x1, x2, x3, x4, ah, al, bh, bl}

def rd4.c(r: Array<U32> & U32, x1: Array<U32>, x2: Array<U32>, x4: Array<U32>, ah: U32,
  al: U32, +i: U32) -> C4:
  (x3, bh) = r
  rd4.d(x4[i], x1, x2, x3, ah, al, bh)

def rd4.b(r: Array<U32> & U32, x1: Array<U32>, x3: Array<U32>, x4: Array<U32>, ah: U32,
  +i: U32) -> C4:
  (x2, al) = r
  rd4.c(x3[i], x1, x2, x4, ah, al, i)

def rd4.a(r: Array<U32> & U32, x2: Array<U32>, x3: Array<U32>, x4: Array<U32>, +i: U32) -> C4:
  (x1, ah) = r
  rd4.b(x2[i], x1, x3, x4, ah, i)

def rd4(w: A4, +i: U32) -> C4:
  match w:
    case A4{x1, x2, x3, x4}:
      rd4.a(x1[i], x2, x3, x4, i)

def Run.cols(~f: W.W64 -> W.W64 -> Acc -> Acc, n: Nat, q: C4, +i: U32, acc: Acc) -> Acc:
  match n:
    case 0n:
      acc
    case 1n+p:
      match q:
        case C4{x1, x2, x3, x4, ah, al, bh, bl}:
          +j = (i + 1 : U32)
          Run.cols(~f, p, rd4(A4{x1, x2, x3, x4}, j), j, f(W.W64{ah, al}, W.W64{bh, bl}, acc))

type C2 is Type:
  C2{x1: Array<U32>, x2: Array<U32>, a: U32, b: U32}

def rd2.b(r: Array<U32> & U32, x1: Array<U32>, a: U32) -> C2:
  (x2, b) = r
  C2{x1, x2, a, b}

def rd2.a(r: Array<U32> & U32, x2: Array<U32>, +j: U32) -> C2:
  (x1, a) = r
  rd2.b(x2[j], x1, a)

# Slot i of two arrays.
def rd2(x1: Array<U32>, x2: Array<U32>, +i: U32) -> C2:
  rd2.a(x1[i], x2, i)

# Slots 2i and 2i + 1 of one array.
type H2 is Type:
  H2{x: Array<U32>, h: U32, l: U32}

def rdp.b(r: Array<U32> & U32, h: U32) -> H2:
  (x, l) = r
  H2{x, h, l}

def rdp.a(r: Array<U32> & U32, +j: U32) -> H2:
  (x, h) = r
  rdp.b(x[(j + 1 : U32)], h)

def rdp(x: Array<U32>, +i: U32) -> H2:
  rdp.a(x[(i * 2 : U32)], (i * 2 : U32))

def Run.two(~f: U32 -> U32 -> Acc -> Acc, n: Nat, q: C2, +i: U32, acc: Acc) -> Acc:
  match n:
    case 0n:
      acc
    case 1n+p:
      match q:
        case C2{x1, x2, a, b}:
          +j = (i + 1 : U32)
          Run.two(~f, p, rd2(x1, x2, j), j, f(a, b, acc))

type P4 is Type:
  P4{x1: Array<U32>, x2: Array<U32>, ah: U32, al: U32, bh: U32, bl: U32}

def rdpp.b(c: H2, x1: Array<U32>, ah: U32, al: U32) -> P4:
  match c:
    case H2{x2, bh, bl}:
      P4{x1, x2, ah, al, bh, bl}

def rdpp.a(c: H2, x2: Array<U32>, +i: U32) -> P4:
  match c:
    case H2{x1, ah, al}:
      rdpp.b(rdp(x2, i), x1, ah, al)

def rdpp(w: A2, +i: U32) -> P4:
  match w:
    case A2{x1, x2}:
      rdpp.a(rdp(x1, i), x2, i)

def Run.pairs(~f: W.W64 -> W.W64 -> Acc -> Acc, n: Nat, q: P4, +i: U32, acc: Acc) -> Acc:
  match n:
    case 0n:
      acc
    case 1n+p:
      match q:
        case P4{x1, x2, ah, al, bh, bl}:
          +j = (i + 1 : U32)
          Run.pairs(~f, p, rdpp(A2{x1, x2}, j), j, f(W.W64{ah, al}, W.W64{bh, bl}, acc))

# Parse: the record of pair i starts at 8 i; its digits are the last len of
# its 20 characters.
type PA is Type:
  PA{x: Array<U32>, st: W.PS}

type PR is Type:
  PR{x: Array<U32>, w: U32}

def PR.of(r: Array<U32> & U32) -> PR:
  (x, w) = r
  PR{x, w}

def Parse.go(n: Nat, q: PR, +b: U32, +k: U32, st: W.PS) -> PA:
  match n:
    case 0n:
      match q:
        case PR{x, w}:
          PA{x, st}
    case 1n+p:
      match q:
        case PR{x, +w}:
          +k2 = (k + 1 : U32)
          Parse.go(p, PR.of(x[(b + (k2 >> 2n : U32) : U32)]), b, k2,
            W.Parse.digit(st, (((w >> U32.to_nat(((k .&. 3 : U32) * 8 : U32)) : U32) .&. 255 : U32) - 48 : U32)))

def Parse.elem.go(r: Array<U32> & U32, +b: U32) -> PA:
  (x, +len) = r
  +k = (20 - len : U32)
  Parse.go(U32.to_nat(len), PR.of(x[(b + (k >> 2n : U32) : U32)]), b, k,
    W.PS{Bool.to_u32(U32.is_ne(len, 0)), 0, 0})

def Parse.elem(x: Array<U32>, +i: U32) -> PA:
  +b = (i * 8 : U32)
  Parse.elem.go(x[(b + 5 : U32)], b)

def Run.parse(n: Nat, q: PA, +i: U32, acc: Acc) -> Acc:
  match n:
    case 0n:
      acc
    case 1n+p:
      match q:
        case PA{x, st}:
          +j = (i + 1 : U32)
          Run.parse(p, Parse.elem(x, j), j, Acc.ps(acc, st))

# The drivers: fill, then time the loop alone.
def Bench.done(acc: Acc, +name: String, +lay: String, +logn: Nat, +t0: Nat, +t1: Nat) ->
  IO(Unit):
  match acc:
    case Acc{h, l}:
      do IO<Unit>:
        t2 : Nat <- IO.now()
        IO.print("bend " ++ name ++ " " ++ lay ++ " n=2^" ++ Nat.show(logn) ++ " fill_ms=" ++
          Nat.show(Nat.sub(t1, t0)) ++ " run_ms=" ++ Nat.show(Nat.sub(t2, t1)) ++ " checksum=" ++
          U32.show(h) ++ ":" ++ U32.show(l))

def Bench.cols.go(~f: W.W64 -> W.W64 -> Acc -> Acc, +name: String, +logn: Nat, +t0: Nat,
  w: A4) -> IO(Unit):
  do IO<Unit>:
    t1 : Nat <- IO.now()
    Bench.done(Run.cols(~f, Nat.pow(2n, logn), rd4(w, 0), 0, Acc{0, 0}), name, "cols", logn, t0, t1)

def Bench.cols(~f: W.W64 -> W.W64 -> Acc -> Acc, +name: String, +logn: Nat, +mode: Nat) ->
  IO(Unit):
  do IO<Unit>:
    t0 : Nat <- IO.now()
    Bench.cols.go(~f, name, logn, t0, Fill.cols(Nat.pow(2n, logn),
      A4{Array.new(U32, logn, 0), Array.new(U32, logn, 0), Array.new(U32, logn, 0),
        Array.new(U32, logn, 0)}, Shape(mode, Gen(seed())), 0, mode))

def Bench.pairs.go(~f: W.W64 -> W.W64 -> Acc -> Acc, +name: String, +logn: Nat, +t0: Nat,
  w: A2) -> IO(Unit):
  do IO<Unit>:
    t1 : Nat <- IO.now()
    Bench.done(Run.pairs(~f, Nat.pow(2n, logn), rdpp(w, 0), 0, Acc{0, 0}), name, "pairs", logn,
      t0, t1)

def Bench.pairs(~f: W.W64 -> W.W64 -> Acc -> Acc, +name: String, +logn: Nat, +mode: Nat) ->
  IO(Unit):
  do IO<Unit>:
    t0 : Nat <- IO.now()
    Bench.pairs.go(~f, name, logn, t0, Fill.pairs(Nat.pow(2n, logn),
      A2{Array.new(U32, 1n+logn, 0), Array.new(U32, 1n+logn, 0)}, Shape(mode, Gen(seed())), 0,
      mode))

def Bench.bin(~f: W.W64 -> W.W64 -> Acc -> Acc, +name: String, +lay: String, +logn: Nat,
  +mode: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(lay, "pairs"), u => Bench.pairs(~f, name, logn, mode),
    u => Bench.cols(~f, name, logn, mode))(Unit{})

# Two columns of four: hi = true takes (a.hi, a.lo), else (a.lo, b.lo).
def Bench.two.go(~f: U32 -> U32 -> Acc -> Acc, +name: String, +logn: Nat, +t0: Nat, c: C2) ->
  IO(Unit):
  do IO<Unit>:
    t1 : Nat <- IO.now()
    Bench.done(Run.two(~f, Nat.pow(2n, logn), c, 0, Acc{0, 0}), name, "cols", logn, t0, t1)

def Bench.two.pick(hi: Bool, w: A4) -> C2:
  match hi w:
    case True{} A4{x1, x2, x3, x4}:
      rd2(x1, x2, 0)
    case False{} A4{x1, x2, x3, x4}:
      rd2(x2, x4, 0)

def Bench.two(~f: U32 -> U32 -> Acc -> Acc, +name: String, +logn: Nat, +mode: Nat, hi: Bool) ->
  IO(Unit):
  do IO<Unit>:
    t0 : Nat <- IO.now()
    Bench.two.go(~f, name, logn, t0, Bench.two.pick(hi, Fill.cols(Nat.pow(2n, logn),
      A4{Array.new(U32, logn, 0), Array.new(U32, logn, 0), Array.new(U32, logn, 0),
        Array.new(U32, logn, 0)}, Shape(mode, Gen(seed())), 0, mode)))

def Bench.parse.go(+logn: Nat, +t0: Nat, x: Array<U32>) -> IO(Unit):
  do IO<Unit>:
    t1 : Nat <- IO.now()
    Bench.done(Run.parse(Nat.pow(2n, logn), Parse.elem(x, 0), 0, Acc{0, 0}), "parse", "text",
      logn, t0, t1)

def Bench.parse(+logn: Nat) -> IO(Unit):
  do IO<Unit>:
    t0 : Nat <- IO.now()
    Bench.parse.go(logn, t0, Fill.text(Nat.pow(2n, logn), Array.new(U32, (logn + 3n : Nat), 0),
      Shape(3n, Gen(seed())), 0))

# selftest: fixed cases that bench.c prints too.
def Show.maybe(m: Maybe<&2, W.W64>) -> String:
  match m:
    case None{}:
      "none"
    case Some{v}:
      W.W64.show(v)

def Show.cmp(c: Cmp) -> String:
  U32.show(W.Cmp.code(c))

def Show.dm(d: W.DM) -> String:
  match d:
    case W.DM{q, r}:
      W.W64.show(q) ++ " " ++ W.W64.show(r)

def Selftest() -> IO(Unit):
  do IO<Unit>:
    IO.print("xxh64 " ++ W.W64.show(W.W64.xxh64(W.W64{0, 0})) ++ " " ++
      W.W64.show(W.W64.xxh64(W.W64{0, 1})) ++ " " ++
      W.W64.show(W.W64.xxh64(W.W64{19088743, 2309737967})) ++ " " ++
      W.W64.show(W.W64.xxh64(W.W64{4294967295, 4294967295})))
    IO.print("show " ++ W.W64.show(W.W64{0, 0}) ++ " " ++ W.W64.show(W.W64{0, 9999}) ++ " " ++
      W.W64.show(W.W64{0, 10000}) ++ " " ++ W.W64.show(W.W64{1, 0}) ++ " " ++
      W.W64.show(W.W64{2328306, 1874919424}) ++ " " ++ W.W64.show(W.W64{2328306, 1874919423}) ++ " " ++
      W.W64.show(W.W64{4294967295, 4294967295}))
    IO.print("read " ++ Show.maybe(W.W64.read("18446744073709551615")) ++ " " ++
      Show.maybe(W.W64.read("18446744073709551616")) ++ " " ++
      Show.maybe(W.W64.read("00042")) ++ " " ++ Show.maybe(W.W64.read("")) ++ " " ++
      Show.maybe(W.W64.read("12a")))
    IO.print("divmod " ++ Show.dm(W.W64.divmod(W.W64{4294967295, 4294967295}, W.W64{0, 3})) ++ " " ++
      Show.dm(W.W64.divmod(W.W64{4294967295, 4294967295}, W.W64{1, 1})) ++ " " ++
      Show.dm(W.W64.divmod(W.W64{4294967295, 4294967295}, W.W64{2, 1410065408})) ++ " " ++
      Show.dm(W.W64.divmod(W.W64{2147483648, 0}, W.W64{2147483648, 1})) ++ " " ++
      Show.dm(W.W64.divmod(W.W64{2147483648, 0}, W.W64{2147483647, 4294967295})) ++ " " ++
      Show.dm(W.W64.divmod(W.W64{19088743, 2309737967}, W.W64{0, 65536})) ++ " " ++
      Show.dm(W.W64.divmod(W.W64{19088743, 2309737967}, W.W64{0, 0})))
    IO.print("mul " ++ W.W64.show(W.W64.mul(W.W64{4294967295, 4294967295}, W.W64{4294967295, 4294967295})) ++
      " " ++ W.W64.show(W.W64.mul(W.W64{19088743, 2309737967}, W.W64{3266489917, 668265295})))
    IO.print("signed " ++ W.I64.show(W.I64{4294967295, 4294967295}) ++ " " ++
      W.I64.show(W.I64{2147483648, 0}) ++ " " ++
      Show.cmp(W.I64.cmp(W.I64{4294967295, 4294967295}, W.I64{0, 1})) ++ " " ++
      Show.cmp(W.W64.cmp(W.W64{4294967295, 4294967295}, W.W64{0, 1})))
    IO.print("addsub " ++ W.W64.show(W.W64.add(W.W64{4294967295, 4294967295}, W.W64{0, 1})) ++ " " ++
      W.W64.show(W.W64.add(W.W64{0, 4294967295}, W.W64{0, 1})) ++ " " ++
      W.W64.show(W.W64.sub(W.W64{0, 0}, W.W64{0, 1})) ++ " " ++
      W.W64.show(W.W64.sub(W.W64{1, 0}, W.W64{0, 1})))

# The dispatch, one def for each op, last op first.
def Main.u32cmp(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "u32cmp"), u => Bench.two(~Step.u32cmp, op, logn, 2n, False{}),
    u => IO.print("usage: bench <op> [cols|pairs] [log2 n]; op: add sub mul div rem div32 div64 cmpu cmps cmpb hash print parse u32add u32mul u32cmp selftest"))(Unit{})

def Main.u32mul(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "u32mul"), u => Bench.two(~Step.u32mul, op, logn, 0n, False{}),
    u => Main.u32cmp(op, lay, logn))(Unit{})

def Main.u32add(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "u32add"), u => Bench.two(~Step.u32add, op, logn, 0n, False{}),
    u => Main.u32mul(op, lay, logn))(Unit{})

def Main.parse(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "parse"), u => Bench.parse(logn),
    u => Main.u32add(op, lay, logn))(Unit{})

def Main.print(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "print"), u => Bench.two(~Step.print, op, logn, 3n, True{}),
    u => Main.parse(op, lay, logn))(Unit{})

def Main.hash(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "hash"), u => Bench.two(~Step.hash, op, logn, 0n, True{}),
    u => Main.print(op, lay, logn))(Unit{})

def Main.cmpb(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "cmpb"), u => Bench.bin(~Step.cmpb, op, lay, logn, 2n),
    u => Main.hash(op, lay, logn))(Unit{})

def Main.cmps(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "cmps"), u => Bench.bin(~Step.cmps, op, lay, logn, 2n),
    u => Main.cmpb(op, lay, logn))(Unit{})

def Main.cmpu(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "cmpu"), u => Bench.bin(~Step.cmpu, op, lay, logn, 2n),
    u => Main.cmps(op, lay, logn))(Unit{})

def Main.div64(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "div64"), u => Bench.bin(~Step.div, op, lay, logn, 5n),
    u => Main.cmpu(op, lay, logn))(Unit{})

def Main.div32(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "div32"), u => Bench.bin(~Step.div, op, lay, logn, 4n),
    u => Main.div64(op, lay, logn))(Unit{})

def Main.rem(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "rem"), u => Bench.bin(~Step.rem, op, lay, logn, 1n),
    u => Main.div32(op, lay, logn))(Unit{})

def Main.div(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "div"), u => Bench.bin(~Step.div, op, lay, logn, 1n),
    u => Main.rem(op, lay, logn))(Unit{})

def Main.mul(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "mul"), u => Bench.bin(~Step.mul, op, lay, logn, 0n),
    u => Main.div(op, lay, logn))(Unit{})

def Main.sub(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "sub"), u => Bench.bin(~Step.sub, op, lay, logn, 0n),
    u => Main.mul(op, lay, logn))(Unit{})

def Main.add(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "add"), u => Bench.bin(~Step.add, op, lay, logn, 0n),
    u => Main.sub(op, lay, logn))(Unit{})

def Main.go(+op: String, +lay: String, +logn: Nat) -> IO(Unit):
  Bool.pick(Unit -> IO(Unit), String.eq(op, "selftest"), u => Selftest(),
    u => Main.add(op, lay, logn))(Unit{})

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
    +op : String = Maybe.default(&2, String, List.get(&2, String, args, 1n), "add")
    +lay : String = Maybe.default(&2, String, List.get(&2, String, args, 2n), "cols")
    +logn : Nat = Maybe.default(&2, Nat, Nat.read(Maybe.default(&2, String, List.get(&2, String, args, 3n), "24")), 24n)
    Main.go(op, lay, logn)
