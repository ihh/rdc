#!/bin/sh
# Fuzz: generate N random models, compile each with --check (IR vs reference on
# every state pair) and run the WASM differential test.  Usage: tests/fuzz.sh N SEED
N=${1:-50}; SEED=${2:-1}; D=out/fuzz-$SEED
rm -rf $D && swipl tests/fuzz.pl -- $N $SEED $D || exit 1
fails=0
for k in $(seq 1 $N); do
  m=$D/$k
  topo=$(echo vn hex moore | cut -d' ' -f$(( k % 3 + 1 )))
  if ! swipl rdc.pl -- $m/model.pl $m --topology=$topo --check --vectors=all > $m/log 2>&1; then
    echo "model $k: compile/check failed"; tail -3 $m/log; fails=$((fails+1)); continue; fi
  if ! node tests/test_wasm.mjs $m > $m/wlog 2>&1; then
    echo "model $k: wasm failed"; tail -5 $m/wlog; fails=$((fails+1)); continue; fi
  if ! NODRIFT=1 node tests/test_dir.mjs $m > $m/dlog 2>&1; then
    echo "model $k: dir failed"; tail -5 $m/dlog; fails=$((fails+1)); fi
done
echo "fuzz seed $SEED: $N models, $fails failures"
[ $fails -eq 0 ]
