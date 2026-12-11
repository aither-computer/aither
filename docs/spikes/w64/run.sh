#!/usr/bin/env bash
# Spike #66: build the Bend bench and its C twin, check the selftest, then
# run each case ROUNDS times, Bend and C in turn, and print the medians.
#
#   docs/spikes/w64/run.sh              # 5 rounds at n = 2^24
#   ROUNDS=3 LOGN=20 docs/spikes/w64/run.sh
#   LOGN=26 CASES="u32add:cols add:cols" OUT=results-26.txt docs/spikes/w64/run.sh
#
# The raw lines go to OUT (default results.txt) beside this script. The
# script fails when a self-test fails, or when the checksums of one case
# differ (between Bend and C, or between runs).
set -euo pipefail
cd "$(dirname "$0")"

ROUNDS=${ROUNDS:-5}
LOGN=${LOGN:-24}
OUT=${OUT:-results.txt}

bend bench.bend -o bench
clang -O2 -o bench_c bench.c
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
./bench selftest > "$tmp/bend.txt"
./bench_c selftest > "$tmp/c.txt"
diff "$tmp/bend.txt" "$tmp/c.txt"
echo "selftest: Bend and C agree"
./bench_c nlzcheck

cases=${CASES:-"u32add:cols u32mul:cols u32cmp:cols add:cols add:pairs sub:cols sub:pairs
mul:cols mul:pairs cmpu:cols cmpu:pairs cmps:cols cmps:pairs cmpb:cols div:cols rem:cols
div32:cols div64:cols hash:cols print:cols parse:cols"}

{
  echo "# $(date -u +%Y-%m-%dT%H:%MZ) $(bend version 2>/dev/null | head -1) $(clang --version | head -1)"
  echo "# before: $(uptime)"
  for _ in $(seq "$ROUNDS"); do
    for c in $cases; do
      ./bench "${c%%:*}" "${c##*:}" "$LOGN"
      ./bench_c "${c%%:*}" "${c##*:}" "$LOGN"
    done
    if [ -z "${CASES:-}" ]; then ./bench_c print4 cols "$LOGN"; fi
  done
  echo "# after: $(uptime)"
} | grep -v 'is available' | tee "$OUT"

python3 - "$OUT" <<'EOF'
import re, statistics, sys
runs, sums = {}, {}
for line in open(sys.argv[1]):
    m = re.match(r'(bend|c) (\S+) (\S+) n=\S+ fill_ms=\S+ run_ms=(\S+) checksum=(\S+)', line)
    if not m:
        continue
    who, op, lay, ms, ck = m.groups()
    lay = 'cols' if lay == 'text' else lay
    runs.setdefault((who, op, lay), []).append(float(ms))
    sums.setdefault(('print' if op == 'print4' else op, lay), set()).add(ck)
med = {k: statistics.median(v) for k, v in runs.items()}
ratio = lambda x, y: f'{x / y:.1f}' if y else 'n/a'
base = {'add': 'u32add', 'sub': 'u32add', 'mul': 'u32mul', 'cmpu': 'u32cmp', 'cmps': 'u32cmp',
        'cmpb': 'u32cmp'}
print('| op | layout | Bend ms | C ms | Bend / C | Bend / U32 loop | checksums |')
print('|---|---|---|---|---|---|---|')
for (who, op, lay) in runs:
    if who != 'bend':
        continue
    b, c = med[(who, op, lay)], med.get(('c', op, lay))
    u = base.get(op)
    vs = f"{ratio(b, med[('bend', u, 'cols')])} ({u})" if ('bend', u, 'cols') in med else ''
    ok = 'match' if len(sums[(op, lay)]) == 1 else 'DIFFER'
    print(f'| {op} | {lay} | {b:g} | {c:g} | {ratio(b, c)} | {vs} | {ok} |')
for (who, op, lay) in runs:
    if who == 'c' and ('bend', op, lay) not in runs:
        ok = 'match' if len(sums[('print' if op == 'print4' else op, lay)]) == 1 else 'DIFFER'
        print(f'| {op} (C only) | {lay} | | {med[(who, op, lay)]:g} | | | {ok} |')
bad = sorted(f'{op} {lay}' for (op, lay), s in sums.items() if len(s) != 1)
if bad:
    sys.exit('checksums differ: ' + ', '.join(bad))
EOF
