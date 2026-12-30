#!/bin/bash
# Bakes the flour and the fire into bloodshot/target/vol: all six runs in order, or only the ones named.
# chase, wake, skid and boom are one long run: each starts from the state the one before it saved.
set -euo pipefail
cd "$(dirname "$0")"
[ $# -gt 0 ] || set -- burst chase wake skid boom plop
mkdir -p out
for n in "$@"; do
  node jobs.mjs "$n"
  rm -rf "../bloodshot/target/vol/$n"; mkdir -p "../bloodshot/target/vol/$n"
  ./flour "$n.json" "../bloodshot/target/vol/$n" > "out/$n.log" 2>&1 || { echo "$n failed"; tail -3 "out/$n.log"; exit 1; }
  echo "$n: $(tail -1 "out/$n.log")"
done
