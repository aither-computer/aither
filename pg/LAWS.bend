# The laws of pg. bend pg/PROOF.bend checks that each one holds.
#
# The codec cuts a stream of bytes into frames, and a frame into C
# strings. These laws say that the cuts give back what was written. The
# numbers of the wire (32-bit lengths) go through U32 arithmetic, which
# the checker does not compute on a variable; the law takes the fact that
# a length comes back as a hypothesis (Fits.size). check.bend tests it at
# run time, and the round trip of each message.

import Base
import ../crypto/crypto.bend as C
import ./wire.bend as W

# No byte of bs is zero.
def NoZero(bs: List<&2, U32>) -> Type:
  match bs:
    case Nil{}:
      Unit
    case h <> t:
      {False{} == U32.is_eq(h, 0) : Bool} & NoZero(t)

# The length bytes that W.frame writes give the length of the body back
# (true when the body is shorter than 4 GB).
def Fits.size(body: List<&2, U32>) -> Type:
  {List.length(&2, U32, body) == W.Frame.size4(W.W.i32(U32.from_nat(1n+1n+1n+1n+List.length(&2, U32, body)))) : Nat}

# A C string: the bytes up to the zero byte are the text, and the bytes
# after it are the rest.
law cstr_cut:
  for +bs: List<&2, U32>
  for +rest: List<&2, U32>
  for ok: NoZero(bs)
  {Done{W.Raw{bs, rest}} == W.Rd.zero(List.append(&2, U32, bs, 0 <> rest)) : W.Dec(W.Raw)}

# A frame that is written and then cut from the front of a stream gives
# the same frame, and the rest of the stream.
law frame_cut:
  for tag: U32
  for +body: List<&2, U32>
  for +rest: List<&2, U32>
  for ok: Fits.size(body)
  {Some{W.Cut{W.Frame{tag, body}, rest}} == W.Frame.cut(List.append(&2, U32, W.Frame.write(W.Frame{tag, body}), rest)) : Maybe<&2, W.Cut>}
