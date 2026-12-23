#!/bin/bash
# fetch <url> <file>: a download that picks up where it was cut off (curl's own --retry starts
# the file again). Source this file to use it.
fetch() {
  local url=$1 out=$2 try code r   # `|| r=`: also under set -e
  mkdir -p "$(dirname "$out")"
  for try in $(seq 1 60); do
    r=0
    code=$(curl -sL -C - --connect-timeout 30 --speed-limit 10000 --speed-time 60 -o "$out" -w '%{http_code}' --fail "$url") || r=$?
    [ "$r" = 0 ] && return 0
    case "$code" in
      416) return 0 ;;                                 # nothing left to get
      400|401|403|404|410) echo "::error::HTTP $code for $url"; return 1 ;;
    esac
    echo "cut off ($r, HTTP $code) at $(cat "$out" 2>/dev/null | wc -c | tr -d " ") bytes, try $try: ${url##*/}"
    sleep $((try < 6 ? try * 5 : 30))
  done
  echo "::error::couldn't download $url"; return 1
}
