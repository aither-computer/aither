# SCRAM-SHA-256 for a client (RFC 5802 and RFC 7677): the password
# authentication of PostgreSQL since version 14. The password never goes
# over the wire; the client proves that it knows it, and checks that the
# server knows it too.
#
# The password goes in as UTF-8 with no SASLprep: a password with only
# ASCII characters works.

import Base
import ../crypto/crypto.bend as C
import ./wire.bend as W

# The value of the attribute k in "a=..,b=..", or empty.
def Attr.find(parts: List<&2, String>, +key: String) -> String:
  match parts:
    case Nil{}:
      ""
    case +h <> t:
      Bool.pick(String, String.starts_with(h, key),
        String.drop(h, String.length(key)), Attr.find(t, key))

def Attr.of(msg: String, k: String) -> String:
  Attr.find(String.split(msg, ','), k ++ "=")

# The first message of the client, with no channel binding ("n,,").
# PostgreSQL takes the user of the startup message, so the user here can
# be empty.
def Scram.bare(user: String, nonce: String) -> String:
  "n=" ++ user ++ ",r=" ++ nonce

def Scram.first(user: String, nonce: String) -> String:
  "n,," ++ Scram.bare(user, nonce)

# The final message of the client, and the signature that the server must
# send back (base64).
type Final is Data:
  Final{message: String, signature: String}

def Final.message(f: Final) -> String:
  match f:
    case Final{message, signature}:
      message

def Final.signature(f: Final) -> String:
  match f:
    case Final{message, signature}:
      signature

def Scram.final.of(+bare: String, +server: String, +nonce: String,
  +salted: List<&2, U32>) -> Final:
  +key = C.Hmac.sha256(salted, C.Bytes.ascii("Client Key"))
  +without = "c=biws,r=" ++ nonce
  +auth = C.Bytes.ascii(bare ++ "," ++ server ++ "," ++ without)
  +proof = C.Bytes.xor(key, C.Hmac.sha256(C.Sha.sha256(key), auth))
  Final{without ++ ",p=" ++ C.Base64.encode(proof),
    C.Base64.encode(C.Hmac.sha256(C.Hmac.sha256(salted, C.Bytes.ascii("Server Key")), auth))}

# The final message from the password, the nonce of the client, and the
# first message of the server ("r=<nonce>,s=<salt>,i=<iterations>").
def Scram.final(password: String, +user: String, +mine: String, +server: String) ->
  W.Dec(Final):
  +nonce = Attr.of(server, "r")
  +iters = Maybe.default(&2, Nat, Nat.read(Attr.of(server, "i")), 0n)
  Bool.pick(W.Dec(Final),
    Bool.and(String.starts_with(nonce, mine), Nat.is_gt(iters, 0n)),
    Done{Scram.final.of(Scram.bare(user, mine), server, nonce,
      C.Pbkdf2.sha256(W.Utf8.encode(password), C.Base64.decode(Attr.of(server, "s")), iters))},
    Fail{"the first SCRAM message of the server is not valid: " ++ server})

# True when the last message of the server ("v=<signature>") has the
# signature of the final message.
def Scram.verify(f: Final, server: String) -> Bool:
  String.eq(Attr.of(server, "v"), Final.signature(f))
