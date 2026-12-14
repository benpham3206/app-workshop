#!/bin/bash
# Scratch only: run a generated app's Mac tests, and when the limit passes, print what the test host
# and testmanagerd are waiting on. usage: diag-watch.sh <app folder> <label> <limit seconds>
set -u
app="$1"; label="$2"; limit="$3"
out="$RUNNER_TEMP/diag/$label"; mkdir -p "$out"
log="$app/docs/quality/evidence/mac-test.log"
rm -f "$log"
echo "#### containers before:"; ls -d "$HOME"/Library/Containers/*neutral* 2>/dev/null || echo "none"
started="$(date '+%Y-%m-%d %H:%M:%S')"
(cd "$app" && make test DEVICE=mac) > "$out/make.log" 2>&1 &
pid=$!
begin=$(date +%s)
host_seen=""
while kill -0 "$pid" 2>/dev/null; do
  sleep 10
  now=$(( $(date +%s) - begin ))
  host="$(pgrep -f "$app/.build/Build/Products/Debug/.*/Contents/MacOS/NeutralPreview" | head -n 1)"
  [ -n "$host" ] && [ -z "$host_seen" ] && { host_seen="$now"; echo "== the test host started at ${now}s"; }
  echo "== ${now}s: $( [ -f "$log" ] && wc -l < "$log" | tr -d ' ' || echo 0 ) lines. $( [ -f "$log" ] && tail -n 1 "$log" | cut -c1-200 )"
  [ "$now" -ge "$limit" ] && break
  # Five minutes with the host up and no result is the hang that run 49408153244 showed.
  [ -n "$host_seen" ] && [ $(( now - host_seen )) -ge 240 ] && break
done
if kill -0 "$pid" 2>/dev/null; then
  echo "#### STILL RUNNING. Processes (all):"
  ps -axo pid,ppid,user,etime,stat,pcpu,command | cut -c1-230 > "$out/ps.txt"
  grep -v -E "/System/Library/(PrivateFrameworks|Frameworks)/.*\.xpc/" "$out/ps.txt" | tail -n 130
  echo "#### The processes that show dialogs or grant rights:"
  grep -E -i "SecurityAgent|UserNotificationCenter|CoreServicesUIAgent|authorizationhost|tccd|secinitd|containermanagerd|syspolicyd|XProtect" "$out/ps.txt"
  host="$(pgrep -f "$app/.build/Build/Products/Debug/.*/Contents/MacOS/NeutralPreview" | head -n 1)"
  if [ -n "$host" ]; then
    echo "#### sample of the test host ($host):"
    sample "$host" 3 -mayDie -file "$out/host.sample.txt" >/dev/null 2>&1
    sed -n '1,140p' "$out/host.sample.txt" | cut -c1-240
    echo "#### open files of the host:"; lsof -p "$host" 2>/dev/null | cut -c1-200 | grep -v -E "\.dylib|/usr/share|/System/Library/Fonts" | head -60
  else
    echo "#### no test host process"
  fi
  tm="$(pgrep -x testmanagerd | head -n 1)"
  [ -n "$tm" ] && { echo "#### sample of testmanagerd:"; sample "$tm" 2 -mayDie -file "$out/testmanagerd.sample.txt" >/dev/null 2>&1; sed -n '1,90p' "$out/testmanagerd.sample.txt" | cut -c1-240; }
  screencapture -x "$out/screen.png" && echo "#### screenshot saved" || echo "#### screencapture failed"
  /usr/bin/log show --start "$started" --style compact --predicate \
    'process == "NeutralPreview" OR process == "testmanagerd" OR process == "tccd" OR process == "secinitd" OR process == "containermanagerd" OR process == "syspolicyd" OR process == "CoreServicesUIAgent" OR process == "UserNotificationCenter" OR process == "SecurityAgent" OR process == "authd" OR (process == "kernel" AND eventMessage CONTAINS[c] "Sandbox") OR eventMessage CONTAINS[c] "NeutralPreview"' \
    > "$out/system.log" 2>&1
  echo "#### system log: $(wc -l < "$out/system.log") lines. Lines that name a refusal, a prompt, or a wait:"
  grep -E -i "deny|denied|prompt|consent|timed out|timeout|refus|not permitted|AUTHREQ|would like|App Data|container" "$out/system.log" | grep -i -E "neutral|testmanager|example" | cut -c1-330 | head -80
  echo "#### the last 60 lines from the host and testmanagerd:"
  grep -E "NeutralPreview|testmanagerd" "$out/system.log" | tail -n 60 | cut -c1-330
  pkill -9 -f "$app/.build/Build/Products" ; pkill -f xcodebuild; kill "$pid" 2>/dev/null
  sleep 3
else
  wait "$pid"; echo "#### make test exit $? after $(( $(date +%s) - begin ))s"
fi
echo "#### containers after:"; ls -d "$HOME"/Library/Containers/*neutral* 2>/dev/null || echo "none"
if [ -f "$log" ]; then
  echo "#### Failures and results in mac-test.log:"
  grep -n -E "error:|Expectation failed|recorded an issue|✘|Test case .*failed|\*\* (TEST|BUILD)|Testing started completed|elapsed|invalidDigitCount" "$log" | cut -c1-600 | head -60
  grep -c "Test case .*passed" "$log"
fi
exit 0
