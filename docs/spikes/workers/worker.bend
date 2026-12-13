# Native worker for #69. A request contains an id, iteration count,
# seed and opaque bytes. Echo the entire buffer with the seed updated.
import Base

def Pipe.read() -> IO(Result<&1, &1, U32 & String, Maybe<&1, Array<U32>>>):
  import "./pipe.c"
  import "./pipe.js"

def Pipe.write(buf: Array<U32>) -> IO(Result<&1, &1, U32 & String, Unit>):
  import "./pipe.c"
  import "./pipe.js"

def work(n: Nat, +x: U32) -> U32:
  match n:
    case 0n:
      x
    case 1n+p:
      +a = U32.xor(x, (x << 13n : U32))
      +b = U32.xor(a, (a >> 17n : U32))
      work(p, U32.xor(b, (b << 5n : U32)))

def update(r: Array<U32> & U32, n: U32) -> Array<U32>:
  (buf, seed) = r
  buf[2] <- work(U32.to_nat(n), seed)
  buf

def job(r: Array<U32> & U32) -> Array<U32>:
  (buf, n) = r
  update(buf[2], n)

def reply(frame: Maybe<&1, Array<U32>>, next: Unit -> IO(Unit)) -> IO(Unit):
  match frame:
    case None{}:
      IO.pure(Unit, Unit{})
    case Some{buf}:
      IO.bind(Unit, Unit, IO.try(Unit, Pipe.write(job(buf[1]))), next)

def loop(fuel: Nat) -> IO(Unit):
  match fuel:
    case 0n:
      IO.die(Unit, 1, "worker frame budget exhausted")
    case 1n+p:
      IO.bind(Maybe<&1, Array<U32>>, Unit,
        IO.try(Maybe<&1, Array<U32>>, Pipe.read()), frame => reply(frame, u => loop(p)))

def main() -> IO(Unit):
  loop(100000n)
