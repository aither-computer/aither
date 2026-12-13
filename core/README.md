# core

Bytes, numbers, text and collections: the base that the other packages
build on. The first module is a library of lemmas. Packed byte buffers
(core-01, #89) and 64-bit integers (core-02, #91) come next.

```bash
bend core/PROOF.bend           # ALL PROOFS CHECK
bend core/PROOF.bend --verdict # checked again by the kernel proved in Lean
```

## Numeric checks

[`numeric.bend`](numeric.bend) compares F32 values for run-time checks.
See the [comparison rules](../docs/numeric-checks.md) for tolerances,
special values and exact comparisons. Run `bend core/check.bend` to test
the helpers.

## The lemma library

`core/lemmas` holds the general facts about `Nat`, `U32` and lists that
proofs need again and again (core-14, #88). **A package proves a general
lemma here, not in its own `PROOF.bend`.**

A package uses a lemma with two imports. The proofs fill the laws (a law
with no proof is a dead claim that live code cannot use); the laws give the
names:

```python
import ../core/lemmas/PROOF.bend as LemmasProof
import ../core/lemmas/LAWS.bend as Lm

def Laws.my_law(a, b):
  Lm.nat_add_comm(a, b)
```

Each law states a fact in its usual direction. To rewrite the other way with
`%e : P`, use `Equal.sym`.

The lemmas are written here, not copied from bend-mathlib: the packages of
aither are self-contained ([`AGENTS.md`](../AGENTS.md)), and the proofs follow the patterns
that `tensor`, `learn` and `pg` already use.

### Nat

| Lemma | Statement | First user |
| --- | --- | --- |
| `nat_add_zero` | `a + 0 == a` | all |
| `nat_add_succ` | `a + (1 + b) == 1 + (a + b)` | all |
| `nat_add_comm` | `a + b == b + a` | core-02 |
| `nat_add_assoc` | `(a + b) + c == a + (b + c)` | core-02 |
| `nat_add_left_comm` | `a + (b + c) == b + (a + c)` | core-02 |
| `nat_add_right_comm` | `(a + b) + c == (a + c) + b` | core-02 |
| `nat_add_interchange` | `(a + x) + (b + y) == (a + b) + (x + y)` | core-02 |
| `nat_double` | `double(n) == n + n` | core-02 |
| `nat_double_add` | `double(a + b) == double(a) + double(b)` | core-02 |
| `nat_mul_zero`, `nat_mul_one` | `a * 0 == 0`, `a * 1 == a` | core-02 |
| `nat_mul_succ` | `a * (1 + b) == a + a * b` | core-02 |
| `nat_mul_comm` | `a * b == b * a` | core-02 |
| `nat_add_mul`, `nat_mul_add` | `(a + b) * c == a*c + b*c`, `a * (b + c) == a*b + a*c` | core-02 |
| `nat_mul_assoc` | `(a * b) * c == a * (b * c)` | core-02 |
| `nat_mul_double` | `double(a) * b == double(a * b)` | core-02 |
| `nat_sub_zero`, `nat_sub_self` | `a - 0 == a`, `a - a == 0` (with a floor) | core-01 |
| `nat_sub_add` | `(a + b) - a == b` | core-01 |
| `nat_divmod_go` | the invariant of `Nat.divmod.go` | core-02 |
| `nat_divmod_go_lt` | its remainder stays below the divisor | core-02 |
| `nat_div_mod` | `(a / b) * b + a mod b == a`, for `b == 1n+bp` | core-01 (hex) |
| `nat_mod_lt` | `a mod b < b`, for `b == 1n+bp` | core-01 (hex) |
| `nat_pow2_add` | `pow2(a + b) == pow2(a) * pow2(b)` | core-02 |
| `nat_lt_irrefl`, `nat_lt_zero` | `not (n < n)`, `not (n < 0)` | core-01 |
| `nat_lt_succ`, `nat_lt_add_succ` | `n < 1 + n`, `a < a + (1 + b)` | core-01 |
| `nat_lt_succ_right` | `x < y` gives `x < 1 + y` | core-02 |
| `nat_lt_of_add` | `m + r == bp` gives `r < 1 + bp` | core-02 |
| `nat_lt_double`, `nat_lt_double_succ` | `x < y` gives `2x < 2y` and `2x + 1 < 2y` | core-02 |
| `false_ne_true`, `absurd` | `False == True` proves `Empty`; `Empty` proves anything | all |

### Words and U32

`Word(n)` is a list of `n` bits, the low bit first, and `U32` is
`U32{Word(32n)}`. The checker does not reduce `U32` arithmetic on a
variable, so the laws go through `Word.to_nat` and `U32.to_nat`, and keep
`2^32` folded as `Lemmas.pow2(32n)`.

| Lemma | Statement | First user |
| --- | --- | --- |
| `word_adc_nat` | `a + b + c == adc(a, b, c) + 2^n * carry(a, b, c)`, for each `n` | core-02 |
| `word_to_nat_lt` | `to_nat(w) < 2^n` | core-02 |
| `u32_add_nat` | `a + b == U32.add(a, b) + 2^32 * u32_carry(a, b)`, on `U32.to_nat` | core-02 |
| `u32_to_nat_lt` | `U32.to_nat(a) < 2^32` | core-02 |

A proof about `U32` must not make the checker compare a `U32` form with
its `Word` form by evaluation: that expands `2^32` (`Nat.double` recurses
on unary numbers) and overflows the stack. Rewrite with a lemma such as
`u32_to_nat_def` (in `PROOF.bend`) first, so the goal and the `Word`
lemma match as written.

### Lists

All are generic in the item type (`for -A: Data`).

| Lemma | Statement | First user |
| --- | --- | --- |
| `list_append_nil` | `xs ++ [] == xs` | core-01 |
| `list_append_assoc` | `(xs ++ ys) ++ zs == xs ++ (ys ++ zs)` | core-01 |
| `list_length_append` | `len(xs ++ ys) == len(xs) + len(ys)` | core-01 |
| `list_take_drop` | `take(xs, n) ++ drop(xs, n) == xs`: the split of a parallel let | core-01 |
| `list_take_append`, `list_drop_append` | `take` and `drop` of `xs ++ ys` at `len(xs)` | core-01 (slice, concat) |
| `list_length_take` | `len(take(xs, n)) == min(n, len(xs))` | core-01 |
| `list_length_drop` | `len(drop(xs, n)) == len(xs) - n` | core-01 |
| `list_length_replicate` | `len(replicate(n, x)) == n` | core-01 |
| `list_length_set` | `len(set(xs, i, x)) == len(xs)` | core-01 |
| `list_get_set` | `get(set(xs, i, x), i) == Some(x)`, for `i < len(xs)` | core-01 (set) |

### Not yet

#618 adds `U32` multiply with no overflow, the uniqueness of division
(`div(q*b + r, b) == q` for `r < b`), and a map with its split lemma.
`learn` and `tensor` still prove their own copies of `take_drop` and
`replicate_length`; they can move to this library.
