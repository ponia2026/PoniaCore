#!/bin/bash
# Per-object size report: raw bytes of the loadable sections and the size after "xz -9e".
# Usage: obj-report.sh <build-tree> <output.csv>
# Every .o under <build-tree> is measured; a driver's cost is the row whose path ends in src/mame/<dir>/<name>.o.
TREE=${1:?usage: obj-report.sh <build-tree> <output.csv>}
OUT=${2:?usage: obj-report.sh <build-tree> <output.csv>}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

find "$TREE" -name '*.o' -path '*/obj/*' > "$TMP/list"
measure() {
    f=$1
    raw=$(wc -c < "$f")
    xzb=$(xz -9e -c "$f" | wc -c)
    printf '%s,%s,%s\n' "$raw" "$xzb" "$f"
}
export -f measure 2>/dev/null || true
if [ -n "${BASH_VERSION:-}" ]; then
    xargs -a "$TMP/list" -P "$(nproc)" -I{} bash -c 'measure "$1"' _ {} > "$TMP/rows"
else
    while IFS= read -r f; do measure "$f"; done < "$TMP/list" > "$TMP/rows"
fi
{ echo "raw_bytes,xz9e_bytes,object"; sort -t, -k2,2nr "$TMP/rows"; } > "$OUT"
awk -F, 'NR>1{r+=$1;x+=$2}END{printf "objects=%d raw=%d xz9e=%d\n", NR-1, r, x}' "$OUT"
