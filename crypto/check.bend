# The run-time checks of crypto: the test vectors of the standards.
# Run: bend crypto/check.bend

import Base
import ./crypto.bend as C

type Check is Data:
  Check{name: String, ok: Bool}

def hex(bytes: List<&2, U32>) -> String:
  C.Hex.show(bytes)

def same(name: String, +got: String, want: String) -> Check:
  Check{name ++ ": " ++ got, String.eq(got, want)}

def repeat(n: Nat, +b: U32) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      b <> repeat(p, b)

def upto(n: Nat, +i: U32) -> List<&2, U32>:
  match n:
    case 0n:
      Nil{}
    case 1n+p:
      i <> upto(p, (i + 1 : U32))

def bytes3() -> List<&2, U32>:
  List.append(&2, U32, upto(256n, 0), List.append(&2, U32, upto(256n, 0), upto(256n, 0)))

def sha(s: String) -> String:
  hex(C.Sha.sha256(C.Bytes.ascii(s)))

def b64(s: String) -> String:
  C.Base64.encode(C.Bytes.ascii(s))

def back(+s: String) -> Bool:
  String.eq(hex(C.Base64.decode(b64(s))), hex(C.Bytes.ascii(s)))

def checks() -> List<&2, Check>:
  [
    same("sha256 of the empty text", sha(""),
      "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
    same("sha256 of abc", sha("abc"),
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
    same("sha256 of 448 bits (two blocks)",
      sha("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
      "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
    same("sha256 of 1000 bytes", hex(C.Sha.sha256(repeat(1000n, 97))),
      "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3"),
    same("sha256 of each byte value", hex(C.Sha.sha256(bytes3())),
      "f3a25aa93aa2fbba28d79260535bbd6a5eb0fc1c24a8b0f04e12b484c1dfe363"),
    same("hmac-sha256, RFC 4231 case 1",
      hex(C.Hmac.sha256(repeat(20n, 11), C.Bytes.ascii("Hi There"))),
      "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
    same("hmac-sha256, RFC 4231 case 2",
      hex(C.Hmac.sha256(C.Bytes.ascii("Jefe"), C.Bytes.ascii("what do ya want for nothing?"))),
      "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
    same("hmac-sha256, RFC 4231 case 6 (a key longer than a block)",
      hex(C.Hmac.sha256(repeat(131n, 170),
        C.Bytes.ascii("Test Using Larger Than Block-Size Key - Hash Key First"))),
      "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"),
    same("pbkdf2-sha256, 1 iteration",
      hex(C.Pbkdf2.sha256(C.Bytes.ascii("password"), C.Bytes.ascii("salt"), 1n)),
      "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"),
    same("pbkdf2-sha256, 4096 iterations",
      hex(C.Pbkdf2.sha256(C.Bytes.ascii("password"), C.Bytes.ascii("salt"), 4096n)),
      "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a"),
    same("base64 of f", b64("f"), "Zg=="),
    same("base64 of fo", b64("fo"), "Zm8="),
    same("base64 of foo", b64("foo"), "Zm9v"),
    same("base64 of foobar", b64("foobar"), "Zm9vYmFy"),
    Check{"base64 decodes what it encodes",
      Bool.and(Bool.and(back(""), back("f")), Bool.and(back("fo"), back("foobar!")))}
  ]

def line(name: String, ok: Bool) -> String:
  Bool.pick(String, ok, "ok    ", "FAIL  ") ++ name

# Prints each check. Gives the count of checks that failed.
def report(cs: List<&2, Check>, failed: U32) -> IO(U32):
  match cs:
    case Nil{}:
      IO.pure(U32, failed)
    case Check{name, +ok} <> t:
      IO.bind(Unit, U32, IO.print(line(name, ok)),
        u => report(t, (failed + Bool.to_u32(Bool.not(ok)) : U32)))

def run() -> IO(U32):
  report(checks(), 0)

def end(failed: U32) -> IO(Unit):
  IO.exit(U32.min(failed, 1))

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), end)
