#!/bin/bash
# step.sh PREV JOB TOOL AGENT OK NEXT NEXTJOB : check and record the last run, close its windows (only those carrying its name), prepare the next
cd "$(dirname "$0")"; PY="${RACE_PY:-python3}"      # needs Pillow
"$PY" check.py $1 | tee answers/$1.result; echo "$1 $2 $3 $4 $5" >> runs.txt
for a in TextEdit Preview Finder; do p=$(pgrep -x $a | head -1); [ -n "$p" ] && ./closew $p "^$1-" | grep close; done
[ -n "$6" ] && ./next.sh $6 $7; exit 0
