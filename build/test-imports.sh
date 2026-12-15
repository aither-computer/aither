#!/usr/bin/env bash
# Black-box tests of the same native checker run on the real repository.
set -euo pipefail
program=$1
here=$PWD
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
git init -q
mkdir -p docs core node tensor column cli
cp "$here/docs/repository.md" docs/
cat > core/base.bend <<'BEND'
import Base
# import ../node/hidden.bend as N
def example() -> String:
  "a quote \" and # and IO
   import ../node/hidden.bend as N"
def mark() -> Char:
  '#'
BEND
echo 'import ./base.bend as B' > core/PROOF.bend
echo 'import ../core/base.bend as B' > node/node.bend
echo 'import ../node/node.bend as N' > cli/main.bend
printf '%s\n' node cli core > cli/PACKAGES
git add .
check_graph() {
  git ls-files -z | "$program"
}
expect() {
  local output
  if output=$(check_graph); then
    echo "unexpected success, expected $*" >&2
    exit 1
  fi
  if [[ $(echo "$output" | LC_ALL=C sort) != "$(printf '%s\n' "$@" | LC_ALL=C sort)" ]]; then
    printf 'unexpected import diagnostics\n%s\n' "$output" >&2
    exit 1
  fi
}
check_graph > /dev/null
echo '| 10 | core | Duplicate |' >> docs/repository.md
expect 'duplicate layer for core'
cp "$here/docs/repository.md" docs/
echo 'def main() -> IO(Unit): IO.print("oops")' >> core/PROOF.bend
expect 'core/PROOF.bend (proof contains an effect)'
echo 'import ./base.bend as B' > core/PROOF.bend
# Aliases and different spellings of one edge must give exactly one line.
printf '%s\n' 'import ../node/node.bend as N' 'import ../node/./node.bend as Alias' > core/bad.bend
git add core/bad.bend
expect 'core/bad.bend -> node/node.bend (layer violation)'
echo 'import ./base.bend as B' > core/bad.bend
echo 'import ./bad.bend as A' >> core/base.bend
expect 'core/bad.bend -> core/base.bend (cycle)' 'core/base.bend -> core/bad.bend (cycle)'
echo 'def file() -> IO(Unit): IO.print("test")' > core/bad.bend
expect 'core/base.bend -> core/bad.bend (effect under PROOF.bend)'
for type in 'Unit & IO(Unit)' 'Unit&IO(Unit)' 'Unit|IO(Unit)'; do
  printf 'import Base\ndef hold(x: %s) -> %s: x\n' "$type" "$type" > core/bad.bend
  expect 'core/base.bend -> core/bad.bend (effect under PROOF.bend)'
done
echo '  import "./test.c"' > core/bad.bend
touch core/test.c
git add core/test.c
# The host file is in core so its presence does not change cli/PACKAGES.
expect 'core/base.bend -> core/bad.bend (effect under PROOF.bend)'
echo 'import Base' > core/bad.bend
echo 'import ../../elsewhere.bend as E' > tensor/bad.bend
git add tensor/bad.bend
expect 'tensor/bad.bend -> invalid path ../../elsewhere.bend (missing or outside repository packages)'
echo 'import /tmp/elsewhere.bend as E' > tensor/bad.bend
expect 'tensor/bad.bend -> invalid path /tmp/elsewhere.bend (missing or outside repository packages)'
echo 'import bend-kit@1.0.0.0/x.bend as X' > tensor/bad.bend
expect 'tensor/bad.bend -> invalid path bend-kit@1.0.0.0/x.bend (missing or outside repository packages)'
echo 'import ../column/x.bend as X' > tensor/bad.bend
touch column/x.bend
git add column/x.bend
expect 'tensor/bad.bend -> column/x.bend (layer violation)'
echo 'import Base' > tensor/bad.bend
mkdir unknown
touch unknown/VERSION
git add unknown/VERSION
expect 'no layer for unknown in docs/repository.md'
git rm -q -f unknown/VERSION
printf '%s\n' cli node > cli/PACKAGES
expect 'cli/PACKAGES expected [cli, core, node], found [cli, node]'
printf '%s\n' cli node core core > cli/PACKAGES
expect 'cli/PACKAGES expected [cli, core, node], found [cli, core, core, node]'
git rm -q -f cli/PACKAGES
expect 'cli/PACKAGES missing for cli/main.bend'
echo 'ok    import gate fixtures'
