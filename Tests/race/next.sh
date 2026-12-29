#!/bin/bash
# next.sh NEXT JOB [PREV] : check the last run on disk, prepare the next one, note the load
cd "$(dirname "$0")"; PY="${RACE_PY:-python3}"      # needs Pillow
[ -n "$3" ] && { echo "== $3"; "$PY" check.py "$3" | tee "answers/$3.result"; }
"$PY" setup.py "$1" "$2"; sleep 2
