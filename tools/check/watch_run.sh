#!/bin/bash
# watch_run.sh <run id> <job name> <pattern>: waits for one job of a workflow run and prints the
# log lines that match. When GitHub drops the job without ever finding a Mac (cancelled, 0 steps),
# it runs it again, up to 8 times: stop this script before you cancel a run yourself.
#   tools/check/watch_run.sh 123456 release "error: |ARCHIVE FAILED|VALID|build-1"
#   tools/check/watch_run.sh 123456 build   "error: |ARCHIVE FAILED|ARCHIVE SUCCEEDED"
repo=${REPO:-$(git remote get-url origin | sed -E 's#(\.git)?/?$##; s#.*[:/]([^/]+/[^/]+)$#\1#')}
A=repos/$repo/actions; R=$1
for n in 1 2 3 4 5 6 7 8; do
  until [ "$(gh api $A/runs/$R --jq .status 2>/dev/null)" = completed ]; do sleep 20; done
  read -r id end steps < <(gh api $A/runs/$R/jobs --jq '.jobs[]|select(.name=="'"$2"'")|"\(.id) \(.conclusion) \(.steps|length)"')
  if [ "$end $steps" != "cancelled 0" ]; then
    echo "=== $R $end"
    gh api $A/jobs/$id/logs 2>&1 | sed 's/^[0-9T:.-]*Z //' | grep -v "36;1m" | grep -E "$3" | cut -c1-330 | awk '!s[$0]++' | tail -60
    exit
  fi
  echo "$(date -u +%H:%M:%S) GitHub dropped it, again"
  for k in 1 2 3 4 5; do gh api -X POST $A/runs/$R/rerun-failed-jobs >/dev/null 2>&1 && break; sleep 30; done
  sleep 25
done
echo "dropped 8 times"; exit 1
