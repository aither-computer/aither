# Run-time checks for the numeric comparison rules used by other packages.
import Base
import ./numeric.bend as N

type Check is Data:
  Check{name: String, ok: Bool}

def float(bits: U32) -> F32:
  match bits:
    case U32{w}:
      F32{w}

def explains(problem: Maybe<&2, String>) -> Bool:
  match problem:
    case None{}:
      False{}
    case Some{+why}:
      Bool.and(String.contains(why, "at 1, got 5, expected 4"),
        Bool.and(String.contains(why, "difference 1"), String.contains(why, "tolerance 0.25")))

def checks() -> List<&2, Check>:
  +inf = float(2139095040)
  +nan = float(2143289344)
  +minus = float(2147483648)
  [
    Check{"absolute tolerance includes its boundary", N.matches(N.Within{0.25, 0.0}, 0.0, 0.25)},
    Check{"relative tolerance uses the larger magnitude",
      N.matches(N.Within{0.0, 0.25}, F32.neg(4.0), F32.neg(3.0))},
    Check{"absolute and relative tolerances add", N.matches(N.Within{0.5, 0.125}, 3.0, 4.0)},
    Check{"just outside the bound fails", Bool.not(N.matches(N.Within{0.5, 0.125}, 2.99, 4.0))},
    Check{"invalid tolerance fails", Bool.not(N.matches(N.Within{F32.neg(1.0), 1.0}, 1.0, 1.0))},
    Check{"NaN fails against a number", Bool.not(N.matches(N.one(), nan, 1.0))},
    Check{"two NaNs fail by default", Bool.not(N.matches(N.one(), nan, nan))},
    Check{"two NaNs pass on request", N.matches(N.BothNaN{}, nan, nan)},
    Check{"one NaN is insufficient", Bool.not(N.matches(N.BothNaN{}, nan, 0.0))},
    Check{"infinities of the same sign match", N.matches(N.one(), inf, inf)},
    Check{"opposite infinities differ", Bool.not(N.matches(N.one(), inf, F32.neg(inf)))},
    Check{"infinity differs from a finite number", Bool.not(N.matches(N.one(), 3.0, inf))},
    Check{"zeros compare equal", N.matches(N.one(), minus, 0.0)},
    Check{"bit comparison distinguishes signed zeros", Bool.not(N.matches(N.SameBits{}, 0.0, minus))},
    Check{"bit comparison distinguishes adjacent floats",
      Bool.not(N.matches(N.SameBits{}, 1.0, float(1065353217)))},
    Check{"a longer sum allows more rounding",
      Bool.and(Bool.not(N.matches(N.one(), 1.0, 1.000001)), N.matches(N.sum(8n), 1.0, 1.000001))},
    Check{"long dot products still detect a percent",
      Bool.not(N.matches(N.dot(1000000n), 1.0, 1.01))},
    Check{"a different vector length fails", Bool.not(N.same(N.one(), [1.0], [1.0, 0.0]))},
    Check{"the first mismatch names the index, values and bound",
      explains(N.first([1.0, 5.0, 8.0], [1.0, 4.0, 7.0], N.Within{0.25, 0.0}, 0n))}
  ]

def report(cs: List<&2, Check>, failed: U32) -> IO(U32):
  match cs:
    case Nil{}:
      IO.pure(U32, failed)
    case Check{name, +ok} <> t:
      IO.bind(Unit, U32, IO.print(Bool.pick(String, ok, "ok    ", "FAIL  ") ++ name),
        u => report(t, (failed + Bool.to_u32(Bool.not(ok)) : U32)))

def run() -> IO(U32):
  report(checks(), 0)

def main() -> IO(Unit):
  IO.bind(U32, Unit, run(), failed => IO.exit(U32.min(failed, 1)))
