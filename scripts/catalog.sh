#!/bin/sh
# scripts/catalog.sh: check and sign the packs in catalog/, and write the archives and the list that
# jmux.jaybulb.com/catalog serves (site/catalog). It uses the built jmux, on a socket of its own.
# JMUX_PACK_KEY is the key file to sign with. A pack whose files changed needs a new version first.
set -e
cd "$(dirname "$0")/.."
BASE=${CATALOG_BASE:-https://jmux.jaybulb.com/catalog}; OUT=${CATALOG_OUT:-site/catalog}; SRC=${CATALOG_SRC:-catalog}
: "${JMUX_PACK_KEY:?the key file to sign with}"
T=$(mktemp -d /tmp/jmuxcat.XXXX); export JMUX_SOCKET="$T/jmux.sock" JMUX_QA=1 JMUX_QA_DIR="$T" XDG_CONFIG_HOME="$T/cfg" JMUX_RUNS="$T/runs" JMUX_PACK_KEY
build/jmux.app/Contents/MacOS/jmux >"$T/log" 2>&1 & PID=$!
trap 'kill $PID 2>/dev/null; rm -rf "${T:?}"' EXIT
i=0; until bin/jmux ping 2>/dev/null | grep -q pong || [ $i -gt 100 ]; do sleep 0.1; i=$((i+1)); done
mkdir -p "$OUT"; : > "$T/entries"
for d in "$SRC"/*/; do
  d=$(cd "$d" && pwd); n=$(basename "$d"); r=$(bin/jmux pack check "$d" 2>&1) || { bin/jmux pack sign "$d" >/dev/null && r=$(bin/jmux pack check "$d"); } || { echo "$n: $r" >&2; exit 1; }
  case "$r" in *", not signed") bin/jmux pack sign "$d" >/dev/null ;; esac
  v=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$d/pack.json"); f="$n-$v.tar.gz"
  printf 'pack\tentry\t%s\t%s\n' "$d" "$BASE/$f" | nc -U "$JMUX_SOCKET" > "$T/one"
  h=$(sed -n 's/.*"hash" : "\([0-9a-f]*\)".*/\1/p' "$T/one"); [ -n "$h" ] || { cat "$T/one" >&2; exit 1; }
  if [ -f "$OUT/index.json" ] && python3 -c 'import json,sys; sys.exit(0 if any(p["name"]==sys.argv[2] and p["version"]==sys.argv[3] and p["hash"]!=sys.argv[4] for p in json.load(open(sys.argv[1]))["packs"]) else 1)' "$OUT/index.json" "$n" "$v" "$h"; then
    echo "error: $n changed since $v was published: give it a new version" >&2; exit 1; fi
  (cd "$d" && COPYFILE_DISABLE=1 tar -czf "$T/$f" ./*) && mv "$T/$f" "$OUT/$f"
  { [ ! -s "$T/entries" ] || printf ',\n'; cat "$T/one"; } >> "$T/entries"; echo "$n $v"
done
{ printf '{"packs": [\n'; cat "$T/entries"; printf ']}\n'; } > "$T/index.json"; python3 -m json.tool "$T/index.json" "$OUT/index.json"
