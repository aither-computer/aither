# crypto

SHA-256, HMAC-SHA-256, PBKDF2-HMAC-SHA-256 and base64, in Bend. The
SCRAM login of `pg` needs them. They are reference versions: correct
against the test vectors of the standards, not fast, and not hardened
against timing attacks. The package imports only Base.

Bytes are a `List<&2, U32>` with one byte in each item.

| Def | Result |
| --- | --- |
| `Sha.sha256(bytes)` | The digest: 32 bytes (FIPS 180-4). |
| `Hmac.sha256(key, msg)` | The HMAC: 32 bytes (RFC 2104). `Hmac.keyed(key)` and `Hmac.with(k, msg)` hash the key once for many messages. |
| `Pbkdf2.sha256(password, salt, iterations)` | The first 32 bytes of the key (RFC 8018). |
| `Base64.encode(bytes)`, `Base64.decode(text)` | RFC 4648, with `=` padding. |
| `Hex.show(bytes)` | Lower-case hex. |
| `Bytes.xor`, `Bytes.be32`, `Bytes.word`, `Bytes.ascii` | Helpers. |

```bash
bend crypto/PROOF.bend   # the laws
bend crypto/check.bend   # the test vectors
```

- `digest_size`, `hmac_size`: a digest and an HMAC have 32 bytes.
- `xor_length`: xor keeps the length of a list.

`check.bend` has the vectors of FIPS 180-4 (empty, "abc", two blocks),
1000 bytes and all byte values (from Python's hashlib), RFC 4231 (cases
1, 2 and 6), PBKDF2-SHA-256 with 1 and 4096 iterations, and RFC 4648.

## Limits

- A message must be shorter than 512 MB (the bit length is one U32).
- Lists, not packed bytes: about 0.2 s for 4096 PBKDF2 iterations.
- No constant-time compare. Do not use these defs where an attacker can
  time them, until the crypto project has native primitives (the kernel
  line, AD-2).
