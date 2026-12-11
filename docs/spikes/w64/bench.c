// Spike #66: the C twin of bench.bend. Same data (xorshift32, same
// shaping), same layouts, same checksum; the ops use uint64_t and int64_t.
//
//   clang -O2 -o bench_c bench.c
//   ./bench_c <op> [cols|pairs] [log2 n]
//   ./bench_c selftest
//   ./bench_c nlzcheck
//
// print4 is C only: the print of bench.bend (chunks of 4 digits) in C.
// The plain print takes one digit at a time, as most C code does.

#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct { uint32_t h, l; } Acc;

static inline uint32_t mix(uint32_t a, uint32_t x) { return ((a << 5) | (a >> 27)) ^ x; }
static inline void acc64(Acc *c, uint64_t v) { c->h = mix(c->h, (uint32_t)(v >> 32)); c->l = mix(c->l, (uint32_t)v); }
static inline void acc32(Acc *c, uint32_t v) { c->h = mix(c->h, v); }

static inline uint32_t xs(uint32_t x) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; return x; }

static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static inline uint64_t rotl(uint64_t x, int r) { return (x << r) | (x >> (64 - r)); }

#define P1 0x9E3779B185EBCA87ULL
#define P2 0xC2B2AE3D27D4EB4FULL
#define P3 0x165667B19E3779F9ULL
#define P4 0x85EBCA77C2B2AE63ULL
#define P5 0x27D4EB2F165667C5ULL

// xxHash64 of 8 bytes (the value, little-endian), seed 0.
static inline uint64_t xxh64(uint64_t v) {
  uint64_t h = P5 + 8;
  h ^= rotl(v * P2, 31) * P1;
  h = rotl(h, 27) * P1 + P4;
  h ^= h >> 33; h *= P2;
  h ^= h >> 29; h *= P3;
  h ^= h >> 32;
  return h;
}

// 20 digits, zero-padded, packed little-endian 4 to a word, and the length.
static inline uint32_t txt(uint64_t v, uint32_t w[5]) {
  char buf[20];
  memset(buf, '0', 20);
  int i = 20;
  do { buf[--i] = (char)('0' + v % 10); v /= 10; } while (v);
  memcpy(w, buf, 20);
  return (uint32_t)(20 - i);
}

// The same text by the algorithm of bench.bend: chunks of 4 digits.
static inline uint32_t word4(uint32_t c) {
  uint32_t d0 = c / 1000, r0 = c % 1000, d1 = r0 / 100, r1 = r0 % 100;
  return 0x30303030u + d0 + (d1 << 8) + ((r1 / 10) << 16) + ((r1 % 10) << 24);
}
static inline uint32_t digits4(uint32_t c) { return 1 + (c >= 10) + (c >= 100) + (c >= 1000); }
static inline uint32_t txt4(uint64_t v, uint32_t w[5]) {
  uint32_t c[5] = {0, 0, 0, 0, 0}, len = 0;
  for (int k = 0; k < 5; k++) {
    c[k] = (uint32_t)(v % 10000);
    v /= 10000;
    if (v == 0) { len = 4 * k + digits4(c[k]); break; }
  }
  for (int k = 0; k < 5; k++) w[k] = word4(c[4 - k]);
  return len;
}

typedef struct { uint32_t ok; uint64_t v; } Parsed;

static inline Parsed parse(const uint32_t *rec) {
  uint32_t len = rec[5];
  Parsed p = { len != 0, 0 };
  for (uint32_t k = 20 - len; k < 20; k++) {
    uint32_t d = ((rec[k >> 2] >> ((k & 3) * 8)) & 255) - 48;
    if (d > 9) p.ok = 0;
    if (__builtin_mul_overflow(p.v, 10, &p.v)) p.ok = 0;
    if (__builtin_add_overflow(p.v, (uint64_t)d, &p.v)) p.ok = 0;
  }
  return p;
}

enum { M_NONE, M_DIV, M_CMP, M_TXT, M_DIV32, M_DIV64 };

// Four words per pair, shaped as in bench.bend's Shape.
static inline void gen(uint32_t *s, int mode, uint32_t q[4]) {
  for (int k = 0; k < 4; k++) { *s = xs(*s); q[k] = *s; }
  uint64_t a = (uint64_t)q[0] << 32 | q[1], b = (uint64_t)q[2] << 32 | q[3];
  if (mode == M_DIV) { b = (b >> (q[3] & 63)) | 1; q[2] = b >> 32; q[3] = (uint32_t)b; }
  if (mode == M_CMP) {
    uint32_t bl = q[3];
    if ((bl & 3) == 0) q[2] = q[0];
    if ((bl & 15) == 0) q[3] = q[1];
  }
  if (mode == M_TXT) { a >>= q[3] & 63; q[0] = a >> 32; q[1] = (uint32_t)a; }
  if (mode == M_DIV32) { q[3] = (q[3] >> (q[2] & 31)) | 1; q[2] = 0; }
  if (mode == M_DIV64) { b >>= q[3] & 31; q[2] = (uint32_t)(b >> 32) | 1; q[3] = (uint32_t)b; }
}

static inline int code(int c) { return c + 1; }

#define OP_W64(name, expr) \
  static inline void name(uint64_t a, uint64_t b, Acc *c) { (void)b; acc64(c, (expr)); }
OP_W64(op_add, a + b)
OP_W64(op_sub, a - b)
OP_W64(op_mul, a * b)
OP_W64(op_div, a / b)
OP_W64(op_rem, a % b)
static inline void op_cmpu(uint64_t a, uint64_t b, Acc *c) { acc32(c, code((a > b) - (a < b))); }
static inline void op_cmpb(uint64_t a, uint64_t b, Acc *c) { acc32(c, code((a > b) - (a < b))); }
static inline void op_cmps(uint64_t a, uint64_t b, Acc *c) {
  int64_t x = (int64_t)a, y = (int64_t)b;
  acc32(c, code((x > y) - (x < y)));
}

typedef void (*BinOp)(uint64_t, uint64_t, Acc *);

#define RUN_COLS(fn) \
  static Acc cols_##fn(uint64_t n, const uint32_t *ah, const uint32_t *al, const uint32_t *bh, const uint32_t *bl) { \
    Acc c = {0, 0}; \
    for (uint64_t i = 0; i < n; i++) \
      fn((uint64_t)ah[i] << 32 | al[i], (uint64_t)bh[i] << 32 | bl[i], &c); \
    return c; \
  } \
  static Acc pairs_##fn(uint64_t n, const uint32_t *a, const uint32_t *b) { \
    Acc c = {0, 0}; \
    for (uint64_t i = 0; i < n; i++) \
      fn((uint64_t)a[2 * i] << 32 | a[2 * i + 1], (uint64_t)b[2 * i] << 32 | b[2 * i + 1], &c); \
    return c; \
  }
RUN_COLS(op_add)
RUN_COLS(op_sub)
RUN_COLS(op_mul)
RUN_COLS(op_div)
RUN_COLS(op_rem)
RUN_COLS(op_cmpu)
RUN_COLS(op_cmps)
RUN_COLS(op_cmpb)

static Acc run_u32add(uint64_t n, const uint32_t *x, const uint32_t *y) {
  Acc c = {0, 0};
  for (uint64_t i = 0; i < n; i++) acc32(&c, x[i] + y[i]);
  return c;
}
static Acc run_u32mul(uint64_t n, const uint32_t *x, const uint32_t *y) {
  Acc c = {0, 0};
  for (uint64_t i = 0; i < n; i++) acc32(&c, x[i] * y[i]);
  return c;
}
static Acc run_u32cmp(uint64_t n, const uint32_t *x, const uint32_t *y) {
  Acc c = {0, 0};
  for (uint64_t i = 0; i < n; i++) acc32(&c, code((x[i] > y[i]) - (x[i] < y[i])));
  return c;
}
static Acc run_hash(uint64_t n, const uint32_t *h, const uint32_t *l) {
  Acc c = {0, 0};
  for (uint64_t i = 0; i < n; i++) acc64(&c, xxh64((uint64_t)h[i] << 32 | l[i]));
  return c;
}
static Acc run_print(uint64_t n, const uint32_t *h, const uint32_t *l) {
  Acc c = {0, 0};
  uint32_t w[5];
  for (uint64_t i = 0; i < n; i++) {
    uint32_t len = txt((uint64_t)h[i] << 32 | l[i], w);
    c.h = mix(mix(mix(c.h, w[0]), w[2]), w[4]);
    c.l = mix(mix(mix(c.l, w[1]), w[3]), len);
  }
  return c;
}
static Acc run_print4(uint64_t n, const uint32_t *h, const uint32_t *l) {
  Acc c = {0, 0};
  uint32_t w[5];
  for (uint64_t i = 0; i < n; i++) {
    uint32_t len = txt4((uint64_t)h[i] << 32 | l[i], w);
    c.h = mix(mix(mix(c.h, w[0]), w[2]), w[4]);
    c.l = mix(mix(mix(c.l, w[1]), w[3]), len);
  }
  return c;
}
static Acc run_parse(uint64_t n, const uint32_t *t) {
  Acc c = {0, 0};
  for (uint64_t i = 0; i < n; i++) {
    Parsed p = parse(t + 8 * i);
    c.h = mix(c.h, (uint32_t)(p.v >> 32));
    c.l = mix(c.l, (uint32_t)p.v + (1 - p.ok));
  }
  return c;
}

static void report(const char *op, const char *lay, int logn, double t0, double t1, double t2, Acc c) {
  printf("c %s %s n=2^%d fill_ms=%.0f run_ms=%.1f checksum=%" PRIu32 ":%" PRIu32 "\n", op, lay, logn,
         t1 - t0, t2 - t1, c.h, c.l);
}

static void show(uint64_t v) {
  uint32_t w[5];
  char s[21];
  uint32_t len = txt(v, w);
  memcpy(s, w, 20);
  s[20] = 0;
  printf("%s", s + 20 - len);
}

static void show_read(const char *s) {
  uint32_t rec[8] = {0};
  size_t len = strlen(s);
  char buf[20];
  memset(buf, 0, 20);
  memcpy(buf + 20 - len, s, len);
  memcpy(rec, buf, 20);
  rec[5] = (uint32_t)len;
  Parsed p = parse(rec);
  if (p.ok) show(p.v); else printf("none");
}

static void show_dm(uint64_t a, uint64_t b) {
  show(b ? a / b : 0);
  printf(" ");
  show(b ? a % b : a);
}

static void selftest(void) {
  printf("xxh64 "); show(xxh64(0)); printf(" "); show(xxh64(1)); printf(" ");
  show(xxh64(0x0123456789abcdefULL)); printf(" "); show(xxh64(UINT64_MAX)); printf("\n");
  printf("show "); show(0); printf(" "); show(9999); printf(" "); show(10000); printf(" ");
  show(1ULL << 32); printf(" "); show(10000000000000000ULL); printf(" ");
  show(9999999999999999ULL); printf(" "); show(UINT64_MAX); printf("\n");
  printf("read "); show_read("18446744073709551615"); printf(" "); show_read("18446744073709551616");
  printf(" "); show_read("00042"); printf(" "); show_read(""); printf(" "); show_read("12a"); printf("\n");
  printf("divmod "); show_dm(UINT64_MAX, 3); printf(" "); show_dm(UINT64_MAX, (1ULL << 32) + 1);
  printf(" "); show_dm(UINT64_MAX, 10000000000ULL); printf(" ");
  show_dm(1ULL << 63, (1ULL << 63) + 1); printf(" "); show_dm(1ULL << 63, (1ULL << 63) - 1);
  printf(" "); show_dm(0x0123456789abcdefULL, 65536); printf(" "); show_dm(0x0123456789abcdefULL, 0);
  printf("\n");
  printf("mul "); show(UINT64_MAX * UINT64_MAX); printf(" "); show(0x0123456789abcdefULL * P2); printf("\n");
  printf("signed -"); show(1); printf(" -"); show(1ULL << 63); printf(" %d %d\n",
         code((-1 > 1) - (-1 < 1)), code((UINT64_MAX > 1) - (UINT64_MAX < 1)));
  printf("addsub "); show(UINT64_MAX + 1); printf(" "); show(0xFFFFFFFFULL + 1); printf(" ");
  show(0 - 1ULL); printf(" "); show((1ULL << 32) - 1); printf("\n");
}

// The leading-zero count of w64.bend (U32.nlz), from the exponent of a
// float, against __builtin_clz for every x > 0.
static int nlzcheck(void) {
  uint64_t bad = 0;
  for (uint64_t i = 1; i <= 0xFFFFFFFFull; i++) {
    uint32_t x = (uint32_t)i, w;
    float f = (float)(x & ~(x >> 1));
    memcpy(&w, &f, 4);
    bad += 158 - (w >> 23) != (uint32_t)__builtin_clz(x);
  }
  printf("nlzcheck: %" PRIu64 " wrong of 4294967295\n", bad);
  return bad != 0;
}

static uint32_t *new_u32(uint64_t n) {
  uint32_t *p = calloc(n, 4);
  if (!p) { perror("calloc"); exit(1); }
  return p;
}

int main(int argc, char **argv) {
  const char *op = argc > 1 ? argv[1] : "add";
  const char *lay = argc > 2 ? argv[2] : "cols";
  int logn = argc > 3 ? atoi(argv[3]) : 24;
  uint64_t n = 1ULL << logn;
  if (!strcmp(op, "selftest")) { selftest(); return 0; }
  if (!strcmp(op, "nlzcheck")) return nlzcheck();

  struct { const char *name; Acc (*cols)(uint64_t, const uint32_t *, const uint32_t *, const uint32_t *, const uint32_t *);
           Acc (*pairs)(uint64_t, const uint32_t *, const uint32_t *); int mode; } bins[] = {
    {"add", cols_op_add, pairs_op_add, M_NONE}, {"sub", cols_op_sub, pairs_op_sub, M_NONE},
    {"mul", cols_op_mul, pairs_op_mul, M_NONE}, {"div", cols_op_div, pairs_op_div, M_DIV},
    {"rem", cols_op_rem, pairs_op_rem, M_DIV}, {"div32", cols_op_div, pairs_op_div, M_DIV32},
    {"div64", cols_op_div, pairs_op_div, M_DIV64}, {"cmpu", cols_op_cmpu, pairs_op_cmpu, M_CMP},
    {"cmps", cols_op_cmps, pairs_op_cmps, M_CMP}, {"cmpb", cols_op_cmpb, pairs_op_cmpb, M_CMP},
  };
  struct { const char *name; Acc (*run)(uint64_t, const uint32_t *, const uint32_t *); int mode, hi; } twos[] = {
    {"u32add", run_u32add, M_NONE, 0}, {"u32mul", run_u32mul, M_NONE, 0}, {"u32cmp", run_u32cmp, M_CMP, 0},
    {"hash", run_hash, M_NONE, 1}, {"print", run_print, M_TXT, 1},
    {"print4", run_print4, M_TXT, 1},
  };

  uint32_t s = 2463534242u, q[4];
  if (!strcmp(op, "parse")) {
    double t0 = now_ms();
    uint32_t *t = new_u32(8 * n);
    for (uint64_t i = 0; i < n; i++) {
      gen(&s, M_TXT, q);
      t[8 * i + 5] = txt((uint64_t)q[0] << 32 | q[1], t + 8 * i);
    }
    double t1 = now_ms();
    Acc c = run_parse(n, t);
    report(op, "text", logn, t0, t1, now_ms(), c);
    return 0;
  }
  for (size_t k = 0; k < sizeof bins / sizeof *bins; k++) {
    if (strcmp(op, bins[k].name)) continue;
    double t0 = now_ms();
    Acc c;
    if (!strcmp(lay, "pairs")) {
      uint32_t *a = new_u32(2 * n), *b = new_u32(2 * n);
      for (uint64_t i = 0; i < n; i++) {
        gen(&s, bins[k].mode, q);
        a[2 * i] = q[0]; a[2 * i + 1] = q[1]; b[2 * i] = q[2]; b[2 * i + 1] = q[3];
      }
      double t1 = now_ms();
      c = bins[k].pairs(n, a, b);
      report(op, lay, logn, t0, t1, now_ms(), c);
    } else {
      uint32_t *x1 = new_u32(n), *x2 = new_u32(n), *x3 = new_u32(n), *x4 = new_u32(n);
      for (uint64_t i = 0; i < n; i++) {
        gen(&s, bins[k].mode, q);
        x1[i] = q[0]; x2[i] = q[1]; x3[i] = q[2]; x4[i] = q[3];
      }
      double t1 = now_ms();
      c = bins[k].cols(n, x1, x2, x3, x4);
      report(op, "cols", logn, t0, t1, now_ms(), c);
    }
    return 0;
  }
  for (size_t k = 0; k < sizeof twos / sizeof *twos; k++) {
    if (strcmp(op, twos[k].name)) continue;
    double t0 = now_ms();
    uint32_t *x1 = new_u32(n), *x2 = new_u32(n), *x3 = new_u32(n), *x4 = new_u32(n);
    for (uint64_t i = 0; i < n; i++) {
      gen(&s, twos[k].mode, q);
      x1[i] = q[0]; x2[i] = q[1]; x3[i] = q[2]; x4[i] = q[3];
    }
    double t1 = now_ms();
    Acc c = twos[k].hi ? twos[k].run(n, x1, x2) : twos[k].run(n, x2, x4);
    report(op, "cols", logn, t0, t1, now_ms(), c);
    return 0;
  }
  fprintf(stderr, "usage: bench_c <op> [cols|pairs] [log2 n]\n");
  return 2;
}
