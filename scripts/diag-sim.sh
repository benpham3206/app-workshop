#!/bin/bash
# Scratch only: what each simulator builds, and how long an iPhone test takes by phase.
# usage: diag-sim.sh <app folder>
set -u
app="$1"; out="$RUNNER_TEMP/diag/sim"; mkdir -p "$out"
cd "$app"
xcrun simctl list -j runtimes > "$out/runtimes.json"
xcrun simctl list -j devices available > "$out/devices.json"
python3 - "$out" <<'PY'
import json, sys
out = sys.argv[1]
runtimes = json.load(open(out + "/runtimes.json"))["runtimes"]
for runtime in runtimes:
    if "iOS" in runtime["identifier"]:
        print(runtime["identifier"].split(".")[-1], runtime.get("version"), runtime.get("buildversion"),
              "supported device types:", len(runtime.get("supportedDeviceTypes", [])), "keys:", sorted(runtime))
devices = json.load(open(out + "/devices.json"))["devices"]
for identifier, found in devices.items():
    if "iOS" in identifier:
        print(identifier.split(".")[-1], [d["name"] for d in found if d["name"].startswith("iPhone")])
PY
duo="$(xcrun simctl list devices available | grep -E "^ +iPhone" | grep -Eo '[0-9A-F-]{36}' | tail -n 1)"
general="$(python3 -c '
import json, re, sys
devices = json.load(open(sys.argv[1]))["devices"]
best = None
for identifier, found in devices.items():
    match = re.search(r"\.iOS-(\d+)-(\d+)$", identifier)
    phones = [d for d in found if d["name"].startswith("iPhone")]
    if match and phones:
        key = (int(match[1]), int(match[2]))
        if not best or key > best[0]:
            best = (key, phones[-1])
print(best[1]["udid"])
' "$out/devices.json")"
echo "#### run.sh picks today: $duo  general runtime: $general"
for id in "$duo" "$general"; do
  echo "#### $(xcrun simctl list devices available | grep "$id" | sed 's/^ *//')"
  time (xcodebuild -project App.xcodeproj -scheme NeutralPreview -destination "id=$id" -showBuildSettings 2>&1 \
    | grep -E "^ +(ARCHS|ONLY_ACTIVE_ARCH|NATIVE_ARCH|NATIVE_ARCH_ACTUAL|CURRENT_ARCH|arch) =|invalidDigitCount" | sort | uniq -c)
done
echo "#### cold boot of the general-runtime iPhone"
time (xcrun simctl boot "$general" && xcrun simctl bootstatus "$general" -b >/dev/null)
log="docs/quality/evidence/iphone-test.log"
args=(-project App.xcodeproj -scheme NeutralPreview -destination "id=$general" -derivedDataPath .build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO)
echo "#### build for testing"
time (xcodebuild "${args[@]}" build-for-testing > "$out/build.log" 2>&1; echo "build exit $?")
echo "x86_64 lines in the build log: $(grep -c x86_64 "$out/build.log")"
grep -m3 -E "invalidDigitCount" "$out/build.log" | cut -c1-200
n=0
for parallel in default NO default; do
  n=$((n+1))
  echo "#### test without building, parallel testing: $parallel"
  extra=(); [ "$parallel" = NO ] && extra=(-parallel-testing-enabled NO)
  time (xcodebuild "${args[@]}" ${extra[@]+"${extra[@]}"} test-without-building > "$out/test-$n-$parallel.log" 2>&1; echo "test exit $?")
  grep -E "Testing started completed|\*\* TEST|Clone|invalidDigitCount" "$out/test-$n-$parallel.log" | grep -v "passed on" | cut -c1-220 | head -6
  grep -c "passed on" "$out/test-$n-$parallel.log"
  grep -E "failed on" "$out/test-$n-$parallel.log" | cut -c1-200 | head
done
exit 0
