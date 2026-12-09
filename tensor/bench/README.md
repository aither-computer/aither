# The speed of the matrix product

```bash
bend tensor/bench/matmul.bend -o matmul
./matmul 512 par            # all cores
./matmul 512 seq
./matmul 512 par --threads 4
```

The program makes two n by n matrices, multiplies them, and prints a
checksum and the time. The time includes the setup of the matrices
(about 27 ms at n = 512).

Measured on 2026-12-09 with bend 2.0.37 on an Apple M4: 10 cores, of
which 4 are performance cores and 6 are efficiency cores. Each time is
the median of three runs.

| n    | Sequential | Parallel | Ratio |
| ---- | ---------- | -------- | ----- |
| 128  | 22 ms      | 7 ms     | 3.1   |
| 256  | 168 ms     | 41 ms    | 4.1   |
| 512  | 1590 ms    | 311 ms   | 5.1   |
| 1024 | 31082 ms   | 2951 ms  | 10.5  |

The first version (2026-11-24) gained 1.9 at each size. The checksums of
the two products are equal, as the law `par_is_seq` states.

## Why the first version gained only 1.9

`variants.bend` times the product alone, with the setup apart, in four
forms (`./variants 512 <form> --threads N`). Times in ms at n = 512:

| Threads | `old` | `shared` | `tree` |
| ------- | ----- | -------- | ------ |
| 1       | 1542  | 1547     | 1458   |
| 2       | 811   | 801      | 759    |
| 4       | 808   | 437      | 432    |
| 10      | 811   | 648      | 277    |

The sequential product takes 1582 ms. Two causes add up:

1. **A parallel call whose arguments are calls stays on two cores.** The
   first `Mat.par` computed `List.length`, then ran
   `a b = Mat.par(p, List.take(rows, half), cols) Mat.par(p, List.drop(rows, half), cols)`.
   Its time is the same at 2, 4 and 10 threads (`old`). The same split
   with the halves made first, in a tree of blocks whose fork takes only
   the fields of a node (`shared`), goes on to 4 threads. A test of
   `pow2`, a fork with plain arguments, gains on each added thread. So in
   bend 2.0.37 a fork reaches more cores when its arguments are already
   values.
2. **Shared lists cost a count on each read.** In `shared`, all blocks read
   the same nodes of the columns. Each read of a node takes a count, and
   the counts of shared nodes go across cores: from 4 to 10 threads the
   time grows (437 to 648 ms). The emitted C shows it: `Mat.row` does a
   `ctr_take` on the node of each column and a `term_keep` on the row.
   With a private copy of the rows and the columns in each block (`tree`),
   the time falls to 277 ms at 10 threads.

`T.Mat.par` is now `tree`:

- `RowTree.of(depth, rows)` cuts the rows in halves, before any fork;
- `Mat.tree` runs the two halves of each fork at the same time, and each
  block multiplies its own copy (`Rows.copy`).

The copies cost about 2 percent at n = 512. They also help the cache: at
n = 1024 the sequential product walks lists that are spread in memory,
and the parallel product walks small, fresh copies. That is why the
ratio there is above the count of cores.

The law `par_is_seq` still holds: `tensor/PROOF.bend` proves that a copy
is the list (`copy_rows`), that the rows of the tree are the rows
(`rows_tree`), and that the product of a tree is the product of its rows
(`tree_seq`).

The upper bound on this machine is near 6: 4 performance cores, and 6
efficiency cores at about a third of the speed. At n = 512 the product
alone runs 5.7 times faster (1582 to 277 ms).

## The data structure for large tensors

`arrays.bend` multiplies with the data in a packed `Array<U32>` (the bits
of each `F32`, row-major), against the lists of `tensor`. Sequential,
one thread, in ms:

| n   | Lists | Array<U32> |
| --- | ----- | ---------- |
| 128 | 33    | 35         |
| 256 | 165   | 247        |
| 512 | 1567  | 1986       |

**Decision: `tensor` keeps its lists of rows.**

- A Bend `Array` is not a flat block of memory. Each read walks a tree of
  depth log2(n) and gives back the array with the value, so a dot product
  is slower than on a list: 1.27 times slower at n = 512.
- An `Array` has one owner, so it cannot go down a fork tree (the Bend
  guide, "shaders"). The parallel product needs lists of blocks anyway.
- The speed for large data comes from parallel blocks with private copies,
  as above, now.
- A product at the speed of C needs a native kernel, the open decision of
  the kernel line (AD-2). It needs a Bend reference and a law check, and
  `tensor` would keep its lists as that reference.

## Other notes

- The sequential product does about 100 million multiply-add steps each
  second (two list walks for each step).
- For comparison, the same product with lists in pure Python 3 takes
  56 ms at n = 128 on this machine (2026-11-24).
