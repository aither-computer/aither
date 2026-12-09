# The laws of crypto. bend crypto/PROOF.bend checks that each one holds.
#
# The checker does not compute U32 arithmetic on a variable, so the laws
# state the shape of the results. check.bend compares the values with the
# test vectors of the standards.

import Base
import ./crypto.bend as C

# A SHA-256 digest has 32 bytes, for each state.
law digest_size:
  for s: C.State
  {32n == List.length(&2, U32, C.Sha.bytes(s)) : Nat}

# An HMAC-SHA-256 has 32 bytes, for each key and message.
law hmac_size:
  for k: C.Keyed
  for msg: List<&2, U32>
  {32n == List.length(&2, U32, C.Hmac.with(k, msg)) : Nat}

# A list joined with xor to a list of the same bytes keeps its length.
law xor_length:
  for +a: List<&2, U32>
  {List.length(&2, U32, a) == List.length(&2, U32, C.Bytes.xor(a, a)) : Nat}
