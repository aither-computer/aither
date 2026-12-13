# Run-time comparisons of F32 results. See docs/numeric-checks.md.
import Base

type Rule is Data:
  Within{abs_tol: F32, rel_tol: F32}
  SameBits{}
  BothNaN{}

# One F32 spacing at 1 for each rounded operation, up to 2^-10.
def budget(n: F32) -> Rule:
  +tol = (F32.clamp(n, 1.0, 8192.0) * 0.00000011920928955078125 : F32)
  Within{tol, tol}

def one() -> Rule:
  budget(1.0)

def sum(n: Nat) -> Rule:
  budget(F32.from_nat(Nat.min(n, 8192n)))

# The inner dimension k counts products in one entry of a matrix product.
def dot(k: Nat) -> Rule:
  budget((2.0 * F32.from_nat(Nat.min(k, 4096n)) : F32))

def magnitude(x: F32) -> U32:
  (F32.bits(x) .&. 2147483647 : U32)

def finite(x: F32) -> Bool:
  U32.is_lt(magnitude(x), 2139095040)

def nan(x: F32) -> Bool:
  U32.is_gt(magnitude(x), 2139095040)

def difference(a: F32, b: F32) -> F32:
  F32.abs((a - b : F32))

def limit(abs_tol: F32, rel_tol: F32, a: F32, b: F32) -> F32:
  (abs_tol + rel_tol * F32.max(F32.abs(a), F32.abs(b)) : F32)

def valid(+t: F32) -> Bool:
  Bool.and(finite(t), F32.is_ge(t, 0.0))

def matches(rule: Rule, +a: F32, +b: F32) -> Bool:
  match rule:
    case SameBits{}:
      Bool.and(Bool.not(nan(a)), U32.is_eq(F32.bits(a), F32.bits(b)))
    case BothNaN{}:
      Bool.and(nan(a), nan(b))
    case Within{+abs_tol, +rel_tol}:
      +bound = limit(abs_tol, rel_tol, a, b)
      Bool.and(Bool.and(valid(abs_tol), valid(rel_tol)),
        Bool.or(F32.is_eq(a, b),
          Bool.and(Bool.and(finite(a), finite(b)),
            Bool.and(finite(bound), F32.is_le(difference(a, b), bound)))))

def tolerance(rule: Rule, a: F32, b: F32) -> String:
  match rule:
    case SameBits{}:
      "same bits (" ++ U32.show(F32.bits(a)) ++ " vs " ++ U32.show(F32.bits(b)) ++ ")"
    case BothNaN{}:
      "both NaN"
    case Within{abs_tol, rel_tol}:
      F32.show(limit(abs_tol, rel_tol, a, b))

def failure(rule: Rule, +got: F32, +want: F32) -> String:
  "got " ++ F32.show(got) ++ ", expected " ++ F32.show(want) ++
  ", difference " ++ F32.show(difference(got, want)) ++
  ", tolerance " ++ tolerance(rule, got, want)

# Only format the first mismatch. The index is zero-based.
def first(xs: List<&2, F32>, ys: List<&2, F32>, +rule: Rule, +i: Nat) ->
  Maybe<&2, String>:
  match xs ys:
    case Nil{} Nil{}:
      None{}
    case +x <> xt +y <> yt:
      Bool.pick(Unit -> Maybe<&2, String>, matches(rule, x, y),
        u => first(xt, yt, rule, 1n+i),
        u => Some{"at " ++ Nat.show(i) ++ ", " ++ failure(rule, x, y)})(Unit{})
    case _ _:
      Some{"different lengths at " ++ Nat.show(i)}

def same(rule: Rule, xs: List<&2, F32>, ys: List<&2, F32>) -> Bool:
  Maybe.is_none(&2, String, first(xs, ys, rule, 0n))
