# crypto: SHA-256, HMAC-SHA-256, PBKDF2-HMAC-SHA-256 and base64.
#
# The SCRAM authentication of PostgreSQL needs them (pg/). Bytes are a
# List<&2, U32> with one byte (0 to 255) in each item. These are reference
# versions in Bend: correct, not fast. A message must be shorter than
# 512 MB (the bit length is one U32).

import Base

# Bytes
# -----

def Bytes.zeros(n: Nat) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      0 <> Bytes.zeros(p)

# The bytes of a and b, each pair joined with xor. The result has the
# length of the shorter list.
def Bytes.xor(a: List<&2, U32>, b: List<&2, U32>) -> List<&2, U32>:
  match a b:
    case x <> xt y <> yt:
      U32.xor(x, y) <> Bytes.xor(xt, yt)
    case _ _:
      Nil{}

# Each byte joined with xor to the same byte k.
def Bytes.xor_with(a: List<&2, U32>, +k: U32) -> List<&2, U32>:
  match a:
    case Nil{}:
      Nil{}
    case x <> t:
      U32.xor(x, k) <> Bytes.xor_with(t, k)

# The four bytes of x, the most significant first.
def Bytes.be32(+x: U32) -> List<&2, U32>:
  [((x >> 24n) .&. 255 : U32), ((x >> 16n) .&. 255 : U32),
   ((x >> 8n) .&. 255 : U32), (x .&. 255 : U32)]

def Bytes.word(+a: U32, +b: U32, +c: U32, +d: U32) -> U32:
  ((a << 24n) .|. (b << 16n) .|. (c << 8n) .|. d : U32)

# The bytes of a text that has only ASCII characters.
def Bytes.ascii(s: String) -> List<&2, U32>:
  match s:
    case SNil{}:
      Nil{}
    case SCon{c, t}:
      Char.to_u32(c) <> Bytes.ascii(t)

def Hex.digit(+v: U32) -> Char:
  Char.from_u32(Bool.pick(U32, U32.is_lt(v, 10), (v + 48 : U32), (v + 87 : U32)))

# The bytes as lower-case hex, two digits for each byte.
def Hex.show(bytes: List<&2, U32>) -> String:
  match bytes:
    case Nil{}:
      SNil{}
    case +b <> t:
      SCon{Hex.digit((b >> 4n : U32)), SCon{Hex.digit((b .&. 15 : U32)), Hex.show(t)}}

# SHA-256 (FIPS 180-4)
# --------------------

type State is Data:
  State{a: U32, b: U32, c: U32, d: U32, e: U32, f: U32, g: U32, h: U32}

def Sha.init() -> State:
  State{1779033703, 3144134277, 1013904242, 2773480762, 1359893119, 2600822924,
    528734635, 1541459225}

def Sha.k() -> List<&2, U32>:
  [1116352408, 1899447441, 3049323471, 3921009573, 961987163, 1508970993,
   2453635748, 2870763221, 3624381080, 310598401, 607225278, 1426881987,
   1925078388, 2162078206, 2614888103, 3248222580, 3835390401, 4022224774,
   264347078, 604807628, 770255983, 1249150122, 1555081692, 1996064986,
   2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711,
   113926993, 338241895, 666307205, 773529912, 1294757372, 1396182291,
   1695183700, 1986661051, 2177026350, 2456956037, 2730485921, 2820302411,
   3259730800, 3345764771, 3516065817, 3600352804, 4094571909, 275423344,
   430227734, 506948616, 659060556, 883997877, 958139571, 1322822218,
   1537002063, 1747873779, 1955562222, 2024104815, 2227730452, 2361852424,
   2428436474, 2756734187, 3204031479, 3329325298]

def Sha.rotr(+x: U32, +n: Nat) -> U32:
  ((x >> n) .|. (x << Nat.sub(32n, n)) : U32)

def Sha.small0(+x: U32) -> U32:
  U32.xor(U32.xor(Sha.rotr(x, 7n), Sha.rotr(x, 18n)), (x >> 3n : U32))

def Sha.small1(+x: U32) -> U32:
  U32.xor(U32.xor(Sha.rotr(x, 17n), Sha.rotr(x, 19n)), (x >> 10n : U32))

def Sha.big0(+x: U32) -> U32:
  U32.xor(U32.xor(Sha.rotr(x, 2n), Sha.rotr(x, 13n)), Sha.rotr(x, 22n))

def Sha.big1(+x: U32) -> U32:
  U32.xor(U32.xor(Sha.rotr(x, 6n), Sha.rotr(x, 11n)), Sha.rotr(x, 25n))

def Sha.ch(+e: U32, f: U32, g: U32) -> U32:
  U32.xor((e .&. f : U32), (U32.not(e) .&. g : U32))

def Sha.maj(+a: U32, +b: U32, +c: U32) -> U32:
  U32.xor(U32.xor((a .&. b : U32), (a .&. c : U32)), (b .&. c : U32))

def Sha.round(s: State, k: U32, w: U32) -> State:
  match s:
    case State{+a, +b, +c, d, +e, +f, +g, h}:
      +t1 = (h + Sha.big1(e) + Sha.ch(e, f, g) + k + w : U32)
      +t2 = (Sha.big0(a) + Sha.maj(a, b, c) : U32)
      State{(t1 + t2 : U32), a, b, c, (d + t1 : U32), e, f, g}

def Sha.rounds(ks: List<&2, U32>, ws: List<&2, U32>, s: State) -> State:
  match ks ws:
    case k <> kt w <> wt:
      Sha.rounds(kt, wt, Sha.round(s, k, w))
    case _ _:
      s

def Sha.at(+w: List<&2, U32>, i: Nat) -> U32:
  Maybe.default(&2, U32, List.get(&2, U32, w, i), 0)

# n more words of the schedule. w: the last 16 words.
def Sha.more(n: Nat, +w: List<&2, U32>) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      +next = (Sha.small1(Sha.at(w, 14n)) + Sha.at(w, 9n) +
        Sha.small0(Sha.at(w, 1n)) + Sha.at(w, 0n) : U32)
      next <> Sha.more(p, List.append(&2, U32, List.drop(&2, U32, w, 1n), [next]))

def Sha.add(s: State, t: State) -> State:
  match s t:
    case State{a, b, c, d, e, f, g, h} State{a2, b2, c2, d2, e2, f2, g2, h2}:
      State{(a + a2 : U32), (b + b2 : U32), (c + c2 : U32), (d + d2 : U32),
        (e + e2 : U32), (f + f2 : U32), (g + g2 : U32), (h + h2 : U32)}

# One block of 16 words.
def Sha.compress(+s: State, +w: List<&2, U32>) -> State:
  Sha.add(s, Sha.rounds(Sha.k(), List.append(&2, U32, w, Sha.more(48n, w)), s))

# The words of the bytes, four bytes in each word.
def Sha.words(bytes: List<&2, U32>) -> List<&2, U32>:
  match bytes:
    case a <> b <> c <> d <> t:
      Bytes.word(a, b, c, d) <> Sha.words(t)
    case _:
      Nil{}

# n blocks of the words.
def Sha.blocks(n: Nat, +ws: List<&2, U32>, s: State) -> State:
  match n:
    case 0n:
      s
    case 1n+p:
      Sha.blocks(p, List.drop(&2, U32, ws, 16n),
        Sha.compress(s, List.take(&2, U32, ws, 16n)))

# The padding after a message of len bytes: 128, zeros, and the bit length.
def Sha.pad(+len: U32) -> List<&2, U32>:
  128 <> List.append(&2, U32,
    Bytes.zeros(U32.to_nat(((119 - (len .&. 63 : U32)) .&. 63 : U32))),
    List.append(&2, U32, [0, 0, 0, 0], Bytes.be32((len << 3n : U32))))

# Hashes msg on from the state s, after prefix bytes that s holds (a
# multiple of 64). For HMAC, s holds the block of the key.
def Sha.from(s: State, prefix: U32, +msg: List<&2, U32>) -> State:
  +all = List.append(&2, U32, msg,
    Sha.pad((prefix + U32.from_nat(List.length(&2, U32, msg)) : U32)))
  Sha.blocks(Nat.div(List.length(&2, U32, all), 64n), Sha.words(all), s)

def Sha.bytes(s: State) -> List<&2, U32>:
  match s:
    case State{a, b, c, d, e, f, g, h}:
      List.append(&2, U32, Bytes.be32(a), List.append(&2, U32, Bytes.be32(b),
      List.append(&2, U32, Bytes.be32(c), List.append(&2, U32, Bytes.be32(d),
      List.append(&2, U32, Bytes.be32(e), List.append(&2, U32, Bytes.be32(f),
      List.append(&2, U32, Bytes.be32(g), Bytes.be32(h))))))))

# The SHA-256 digest of the bytes: 32 bytes.
def Sha.sha256(msg: List<&2, U32>) -> List<&2, U32>:
  Sha.bytes(Sha.from(Sha.init(), 0, msg))

# HMAC-SHA-256 (RFC 2104)
# -----------------------

# The states after the inner and the outer block of a key. A key that is
# used many times (PBKDF2) is hashed only once.
type Keyed is Data:
  Keyed{inner: State, outer: State}

# The key as one block of 64 bytes.
def Hmac.block(+key: List<&2, U32>) -> List<&2, U32>:
  +k = Bool.pick(List<&2, U32>, Nat.is_gt(List.length(&2, U32, key), 64n),
    Sha.sha256(key), key)
  List.append(&2, U32, k, Bytes.zeros(Nat.sub(64n, List.length(&2, U32, k))))

def Hmac.keyed.of(+block: List<&2, U32>) -> Keyed:
  Keyed{Sha.compress(Sha.init(), Sha.words(Bytes.xor_with(block, 54))),
    Sha.compress(Sha.init(), Sha.words(Bytes.xor_with(block, 92)))}

def Hmac.keyed(key: List<&2, U32>) -> Keyed:
  Hmac.keyed.of(Hmac.block(key))

def Hmac.with(k: Keyed, msg: List<&2, U32>) -> List<&2, U32>:
  match k:
    case Keyed{i, o}:
      Sha.bytes(Sha.from(o, 64, Sha.bytes(Sha.from(i, 64, msg))))

# The HMAC-SHA-256 of msg with key: 32 bytes.
def Hmac.sha256(key: List<&2, U32>, msg: List<&2, U32>) -> List<&2, U32>:
  Hmac.with(Hmac.keyed(key), msg)

# PBKDF2-HMAC-SHA-256 (RFC 8018)
# ------------------------------

def Pbkdf2.go(n: Nat, +k: Keyed, +u: List<&2, U32>, acc: List<&2, U32>) ->
  List<&2, U32>:
  match n:
    case 0n:
      acc
    case 1n+p:
      +next = Hmac.with(k, u)
      Pbkdf2.go(p, k, next, Bytes.xor(acc, next))

# The first 32 bytes of the key from a password and a salt, with the
# count of iterations (at least 1).
def Pbkdf2.sha256(password: List<&2, U32>, salt: List<&2, U32>, iters: Nat) ->
  List<&2, U32>:
  +k = Hmac.keyed(password)
  +u = Hmac.with(k, List.append(&2, U32, salt, [0, 0, 0, 1]))
  Pbkdf2.go(Nat.sub(iters, 1n), k, u, u)

# Base64 (RFC 4648)
# -----------------

def Base64.char(+v: U32) -> Char:
  Char.from_u32(Bool.pick(U32, U32.is_lt(v, 26), (v + 65 : U32),
    Bool.pick(U32, U32.is_lt(v, 52), (v + 71 : U32),
      Bool.pick(U32, U32.is_lt(v, 62), (v - 4 : U32),
        Bool.pick(U32, U32.is_eq(v, 62), 43, 47)))))

# The value of a character, or 64 for a character that is not in the
# alphabet.
def Base64.value(+c: U32) -> U32:
  Bool.pick(U32, Bool.and(U32.is_ge(c, 65), U32.is_le(c, 90)), (c - 65 : U32),
    Bool.pick(U32, Bool.and(U32.is_ge(c, 97), U32.is_le(c, 122)), (c - 71 : U32),
      Bool.pick(U32, Bool.and(U32.is_ge(c, 48), U32.is_le(c, 57)), (c + 4 : U32),
        Bool.pick(U32, U32.is_eq(c, 43), 62,
          Bool.pick(U32, U32.is_eq(c, 47), 63, 64)))))

def Base64.four(+n: U32, +keep: Nat) -> String:
  String.append(String.take(
    SCon{Base64.char(((n >> 18n) .&. 63 : U32)), SCon{Base64.char(((n >> 12n) .&. 63 : U32)),
      SCon{Base64.char(((n >> 6n) .&. 63 : U32)), SCon{Base64.char((n .&. 63 : U32)), SNil{}}}}},
    keep), String.take("==", Nat.sub(4n, keep)))

def Base64.encode(bytes: List<&2, U32>) -> String:
  match bytes:
    case a <> b <> c <> t:
      Base64.four(((a << 16n) .|. (b << 8n) .|. c : U32), 4n) ++ Base64.encode(t)
    case a <> b <> Nil{}:
      Base64.four(((a << 16n) .|. (b << 8n) : U32), 3n)
    case a <> Nil{}:
      Base64.four((a << 16n : U32), 2n)
    case Nil{}:
      ""

def Base64.values(s: String) -> List<&2, U32>:
  match s:
    case SNil{}:
      Nil{}
    case SCon{c, t}:
      Base64.value(Char.to_u32(c)) <> Base64.values(t)

def Base64.take(vs: List<&2, U32>) -> List<&2, U32>:
  match vs:
    case a <> b <> +c <> +d <> t:
      +n = ((a << 18n) .|. (b << 12n) .|. ((c .&. 63 : U32) << 6n) .|. (d .&. 63 : U32) : U32)
      +bytes = Bytes.be32(n)
      List.append(&2, U32,
        List.take(&2, U32, List.drop(&2, U32, bytes, 1n),
          Bool.pick(Nat, U32.is_eq(c, 64), 1n, Bool.pick(Nat, U32.is_eq(d, 64), 2n, 3n))),
        Base64.take(t))
    case _:
      Nil{}

# The bytes of a base64 text. "=" ends the data; other characters that
# are not in the alphabet give wrong bytes.
def Base64.decode(s: String) -> List<&2, U32>:
  Base64.take(Base64.values(s))
