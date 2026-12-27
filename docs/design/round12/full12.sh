# the last full run, everything on disk is what the report says: sh full12.sh
cd "$(dirname "$0")"; T=../looks/touch3.txt; A=../looks/audit.txt; : > $T; : > $A
(for b in App12 App12p App12o States12 Duo12; do ONLY=$b node audit12.js >> $A 2>&1; done; echo "== end $(date -u +%H:%M)" >> $A) &
for t in touch12 touch12b touch12c; do echo "== $t" >> $T; node $t.js >> $T 2>&1; done
echo "== touch12d" >> $T; for b in App12 App12p App12o States12 Duo12; do echo "-- $b" >> $T; ONLY=$b node touch12d.js >> $T 2>&1; done
echo "== end $(date -u +%H:%M)" >> $T
wait
