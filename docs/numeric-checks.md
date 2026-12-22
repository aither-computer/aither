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

## Repeating a run

`aither run` records what `aither verify` needs to train again and compare:

| Parameter in `run.json` | Meaning |
| --- | --- |
| `data_sha256` | SHA-256 of the CSV file, byte for byte |
| `target`, `features` | Label column and the feature columns in file order |
| `seed`, `test`, `train`, `split` | The seed, the size of each side and the name of the split algorithm |
| `steps`, `rate`, `order` | The training settings and the name of the reduction order |
| `aither`, `platform`, `cpu`, `executable_blake3`, `math_sha256` | The build: version, target, whether the CPU has FMA and AVX2, the BLAKE3 digest of the program (as `b3sum` prints it), and the SHA-256 of a sample of `exp` and `ln` |
| `tolerance_abs`, `tolerance_rel`, `tolerance_reason` | How far another build may be, and why |

Training uses one thread and adds `f32` values row by row in split order,
then feature by feature. The number of cores cannot change a result. Rust
does not reorder or fuse `f32` operations, so every step has the bits that
IEEE 754 prescribes, except for `exp` and `ln`, which come from the math
library of the system. This gives two rules:

- **The same build must give the same bits.** All five build parameters
  must match. A difference of one bit fails.
- **Another build must stay within `4 sqrt(rows x steps) ε`,** absolute and
  relative, for each weight, bias, loss and accuracy. Two libraries that are
  each within 2 units in the last place differ by at most 4. A parameter
  adds up one such term per row and step, and errors without a common sign
  grow as the square root of their number. For Iris this is 9.0e-5 after 300
  steps and 1.2e-4 after 500.

The second rule is a stated tolerance and not a proved bound. It assumes
well-scaled features and a learning rate at which training settles. The
classifier checks measure it: when every `exp` and `ln` moves by up to 2
units at random, Iris ends at most 1.2e-6 away, and one training step more
or less is outside the tolerance. An accuracy moves in steps of one test
row, so with few test rows it must be equal.

The build check has limits. `math_sha256` samples 8192 values: two libraries
that agree on all of them and differ elsewhere count as the same build, and
`verify` then reports a difference that only the library made. The digest of
the program covers the code that trains, not the operating system or the
hardware. `verify` repeats what `Recipe::train` and `aither run` do. It cannot
repeat a run that a program put together itself, as `examples/iris.rs` does,
or one from before these parameters.
