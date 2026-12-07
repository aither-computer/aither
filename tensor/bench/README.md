# The speed of the matrix product

```bash
bend tensor/bench/matmul.bend -o matmul
./matmul 256 par
./matmul 256 seq
```

The program makes two n by n matrices, multiplies them, and prints a
checksum and the time. The time includes the setup of the matrices.

Measured on 2026-11-24: Apple M4, 10 cores, bend 2.0.37, one run each.

| n   | Sequential | Parallel | Ratio |
| --- | ---------- | -------- | ----- |
| 64  | 3 ms       | 2 ms     | 1.5   |
| 128 | 21 ms      | 11 ms    | 1.9   |
| 256 | 166 ms     | 87 ms    | 1.9   |
| 512 | 1546 ms    | 819 ms   | 1.9   |

For comparison, the same product with lists in pure Python 3 takes 56 ms
at n = 128 on this machine.

## What the numbers tell

- The sequential product does about 100 million multiply-add steps each
  second.
- The parallel product is only 1.9 times faster on 10 cores. The cause is
  not known yet. One possible cause: all rows read the same list of
  columns, and the Bend guide says that a shared value costs an atomic
  count for each read.
- The checksums of the two products are equal, as the law `par_is_seq`
  states.
