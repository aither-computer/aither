# Numeric checks

Bend checks shapes and structure in proofs. The checker leaves floating
point operations unevaluated. Test the numbers in `check.bend` against an
independent answer. Use [core/numeric.bend](../core/numeric.bend) for the
comparison.

## Which comparison to use

For two finite values, accept the result when

```text
|got - expected| <= abs_tol + rel_tol * max(|got|, |expected|)
```

The absolute term covers a result near zero. The relative term makes the
test symmetric and scales with the larger magnitude. Both tolerances must
be finite and nonnegative. A bound that overflows cannot justify a match.

| Result | Rule | Default for both tolerances |
| --- | --- | --- |
| One rounded operation | `N.one()` | ε |
| Sum of n terms | `N.sum(n)` | n ε |
| Dot product of k terms | `N.dot(k)` | 2k ε |
| Entry in an m by k times k by n product | `N.dot(k)` | 2k ε |
| Copy, reshape, transpose, sort or a lossless print and parse | `N.SameBits{}` | Exact bits |
| Both values must be NaN | `N.BothNaN{}` | Both must be NaN |

Here ε = 2⁻²³, the spacing between 1 and the next larger F32. Allow one
spacing per rounding, counting a multiply and an add for each term of a
dot product. The number of output entries has no bearing on the error in
one entry. Clamp the count of roundings to the range 1 through 8192. This
caps each default at 2⁻¹⁰, just under 0.1%, even for long reductions.

These are defaults for tests on well-scaled inputs. They do not bound
every possible floating point error. A small nonzero signal can disappear
inside the absolute tolerance. Cancellation can also leave a small result
with a large absolute error. For such cases, scale the inputs or choose
`N.Within{abs_tol, rel_tol}` and explain the error estimate next to the
test. Keep an independent reference or a small exact example alongside
checks that compare two implementations.

## Special values

- A NaN fails every ordinary comparison, including a comparison with the
  same NaN payload. Ask explicitly for `N.BothNaN{}` to test that case.
- An infinity matches only an infinity of the same sign.
- The two zeros compare equal numerically. `N.SameBits{}` distinguishes
  them. Use exact bits for an algorithm that promises the same order of
  arithmetic, such as the parallel and sequential rows of tensor matmul.
- When `core-04` adds F64, use the same rules with ε = 2⁻⁵² and compare
  both words for bit equality. Keep the reference values in F64.

## Using the helpers

Import the module from a package with `import ../core/numeric.bend as N`.
`N.matches(rule, got, expected)` returns a Boolean for one value.
`N.same(rule, xs, ys)` also checks the lengths. Use
`N.first(xs, ys, rule, 0n)` to report the first mismatch, with its
zero-based index, values, difference and tolerance. The result is
`None{}` on success or `Some{why}` on failure.

Run `bend core/check.bend` for boundary and special-value cases and
`bend tensor/check.bend` for the comparisons on real operators. The sums
of [1, 2⁻²⁴, 2⁻²⁴] in opposite orders differ by one spacing and pass.
Multiplying the result of `Vec.dot` in `Mat.row` by 1.01 in a temporary
copy made the matrix check exit 1. The first entry was 58.579998,
the reference was 58, and the allowed difference was 0.000042614935.
