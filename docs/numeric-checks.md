# Numerical checks

Use independent answers for floating-point tests, not the same algorithm
with a different wrapper. For finite values accept

```text
|got - expected| <= abs_tol + rel_tol * max(|got|, |expected|)
```

Use finite, nonnegative tolerances. The absolute term covers values near
zero. The relative term scales symmetrically. Reject a non-finite bound.

| Result | Default absolute and relative tolerance |
| --- | --- |
| One rounded operation | ε |
| Sum of n terms | n ε |
| Dot product of k terms | 2k ε |
| Entry in a matrix product with inner dimension k | 2k ε |
| Lossless storage, copy or reorder | Exact bits |

Use `f32::EPSILON` (2⁻²³) or `f64::EPSILON` (2⁻⁵²), and clamp the number
of roundings to 1 through 8192. These are defaults for well-scaled inputs,
not forward error bounds for ill-conditioned problems. Explain a different
bound next to the test. A NaN never counts as an ordinary match. Test
non-finite results explicitly. Compare `to_bits()` when signed zero matters.

The [classifier checks](../crates/aither-learn/tests/learn.rs) include a
hand-computed gradient, stable softmax, loss before each update and the
original seeded Iris holdout. The same order must reproduce the same model
on the same build. Check the class labels independently of the loss.
