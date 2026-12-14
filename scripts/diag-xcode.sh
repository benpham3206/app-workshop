#!/bin/bash
# Run one Xcode test from the factory's suite, print how far its xcodebuild log gets every 30 seconds,
# and when the time limit passes, print what is still running and the end of the log.
# usage: diag-xcode.sh <unittest id> <evidence log name> <limit in half minutes>
set -u
test_id="$1"; log_name="$2"; limit="$3"
out="$RUNNER_TEMP/$log_name.unittest.log"
touch "$RUNNER_TEMP/start-$log_name"
cd tests/generation
APP_WORKSHOP_XCODE=1 python3 -m unittest -v "$test_id" > "$out" 2>&1 &
pid=$!
find_log() { find "${TMPDIR:-/tmp}" /private/var/folders -name "$log_name" -newer "$RUNNER_TEMP/start-$log_name" 2>/dev/null | head -n 1; }
for i in $(seq 1 "$limit"); do
  sleep 30
  kill -0 "$pid" 2>/dev/null || break
  log="$(find_log)"
  if [ -n "$log" ]; then
    echo "== $((i * 30))s: $(wc -l < "$log" | tr -d ' ') lines. Last: $(tail -n 1 "$log" | cut -c1-260)"
  else
    echo "== $((i * 30))s: no $log_name yet"
  fi
done
log="$(find_log)"
if kill -0 "$pid" 2>/dev/null; then
  echo "#### STILL RUNNING at the limit. Processes:"
  ps -axo pid,etime,pcpu,rss,command | grep -E "xcodebuild|xctest|XCTRunner|swift-frontend|swift-driver|testmanagerd|ibtool|actool|clang|/ld |simctl|CoreSimulator|\.app/Contents/MacOS" | grep -v grep | cut -c1-240
  echo "#### Memory:"; vm_stat | head -8; sysctl -n vm.swapusage
  echo "#### The last 150 lines of the xcodebuild log:"
  [ -n "$log" ] && tail -n 150 "$log" | cut -c1-400
  pkill -f xcodebuild; kill "$pid"
  exit 0
fi
wait "$pid"; echo "#### unittest exit $?"
echo "#### The unittest output, last 220 lines:"
tail -n 220 "$out" | cut -c1-400
if [ -n "$log" ]; then
  echo "#### Errors in the xcodebuild log:"
  grep -n -E "error:|\*\* (TEST|BUILD)|Testing failed|failed|Executed [0-9]+ tests" "$log" | head -n 60 | cut -c1-400
fi
exit 0
