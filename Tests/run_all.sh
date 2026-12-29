#!/bin/sh
# run_all.sh <bcu>: every suite that uses no model, in about 5 minutes. Each suite gets its OWN COPY of the program:
# macOS captures badly when two processes run from the same file. Suites that measure time or keep a pop-up open run alone: macOS shuts an open menu when any other app opens one. Nothing shows on screen.
R=$(cd "$(dirname "$0")/.." && pwd); D=$(mktemp -d); one() { cp "$B" "$D/b-$1"; mkdir -p "$D/o-$1"; BCU="$D/b-$1" python3 "$R/Tests/$1_test.py" ${2:-"$D/o-$1"} $3 > "$D/$1.txt" 2>&1; echo "$1: $(grep -E '[0-9]+/[0-9]+ passed' "$D/$1.txt" | tail -1)"; grep -E '^FAIL|Traceback' "$D/$1.txt" | cut -c1-500; }
B=${1:-$R/.build/release/bcu}; for t in app door more pad rights show swiftui web web_loop web_more; do one $t & done; wait; one bench; one docs; one speed; one trap 10 5; echo "details: $D"
