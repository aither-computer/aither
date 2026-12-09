# The proofs of the laws in LAWS.bend. Run: bend crypto/PROOF.bend

import Base
import ./crypto.bend as C
import ./LAWS.bend as Laws

def Laws.digest_size(s):
  match s:
    case C.State{a, b, c, d, e, f, g, h}:
      {==}

def Laws.hmac_size(k, msg):
  match k:
    case C.Keyed{i, o}:
      Laws.digest_size(C.Sha.from(o, 64, C.Sha.bytes(C.Sha.from(i, 64, msg))))

def Laws.xor_length(a):
  match a:
    case Nil{}:
      {==}
    case +h <> +t:
      %Laws.xor_length(t) : {1n+List.length(&2, U32, t) == 1n+_ : Nat}
      {==}
