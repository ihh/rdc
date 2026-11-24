#!/bin/sh
# Compile one model into the viewer and serve it:
#   tools/demo.sh MODEL.pl [rdc options...]
# The build goes to viewer/models/local/NAME (untracked) and is listed first in
# the viewer's model menu. PORT (default 8000) sets the server's port; PACE=time
# starts the speed control in simulated time units per second.
set -e
[ -n "$1" ] || { echo "usage: tools/demo.sh MODEL.pl [rdc options...]" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
model=$1; shift
name=$(basename "$model" .pl)
out=$here/viewer/models/local/$name
mkdir -p "$out"
swipl "$here/rdc.pl" -- "$model" "$out" "$@"
cp "$model" "$out/source.pl"
# local catalogue: every build in viewer/models/local
( cd "$here/viewer/models/local"; first=1; echo '['
  for d in */; do d=${d%/}; [ -f "$d/model.wasm" ] || continue
    [ $first = 1 ] || echo ','; first=0
    pace=sweeps; [ "$d" = "$name" ] && [ -n "$PACE" ] && pace=$PACE
    printf ' {"name":"local/%s","title":"%s (local)","pace":"%s","source":"models/local/%s.pl","sourceUrl":"models/local/%s/source.pl"}' "$d" "$d" "$pace" "$d" "$d"
  done; echo; echo ']' ) > "$here/viewer/models/local/index.json"
port=${PORT:-8000}
echo "open http://localhost:$port/viewer/?model=local/$name"
cd "$here" && exec python3 -m http.server "$port"
