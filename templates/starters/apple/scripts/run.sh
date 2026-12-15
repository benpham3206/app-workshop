#!/bin/sh
# Build and launch the app on one device, or run its tests there.
#
#   scripts/run.sh run  [iphone|ipad|mac|watch]
#   scripts/run.sh test [iphone|ipad|mac|watch]
#   scripts/run.sh perf [iphone|ipad|mac|watch]
#   scripts/run.sh audit [iphone|ipad]
#   scripts/run.sh ci
#   scripts/run.sh shots
#
# With no device, the first one this app was generated for is used. `test` runs the unit tests;
# `perf` runs the measures in AppUITests on the Measure build and scripts/perf.py records them. `audit` runs
# Apple's accessibility audit on the first screen, every part of Settings, and the first-run questions, on an
# iPhone or iPad Simulator, once, with Increase Contrast on, and puts the simulator's appearance and Increase
# Contrast back as it found them. It also runs the tests of its own readings of contrast, text growth, and clipping,
# and it passes only when every one of these tests ran and passed, by name. Set TEST_RUNNER_AUDIT_PICTURES to a
# folder to keep a picture of each screen the audit read.
# `ci` runs native macOS unit tests when enabled and builds iOS/watchOS targets, the UI tests
# included, without booting a Simulator. Evidence goes to
# docs/quality/evidence/. `shots` draws the pictures that `make design`
# and `make see` ask for. Set SIMULATOR_ID to pick a simulator. Otherwise a booted one of the right kind
# is used, then one on the newest runtime that serves every device. A runtime made for one
# device, such as iOS-27-2-iPhone19-4 for iPhone Duo, is the last choice. Set DEVICE_ID to a
# connected device's identifier to run there instead; the build is then signed with the team set
# in Xcode. If Xcode is not the active developer directory, set DEVELOPER_DIR to its
# Contents/Developer.
#
# Each build and test goes through tools/run_limited.py. It prints a progress line every 30 seconds,
# waits while another run of this script on this Mac is using Xcode, and at its limit stops with the
# last lines and the process list. XCODE_LIMIT sets the limit in seconds: 1800 for a build or the
# unit tests, and 3600 for perf and for the audit.
set -eu
CDPATH= cd "$(dirname "$0")/.."

devices="{{RUN_DEVICES}}"
app_scheme="{{APP_SCHEME}}"
# The built app is named after the product, spaces included; the scheme is not.
app_file="{{APP_FILE}}"
watch_scheme="{{WATCH_SCHEME}}"
test_scheme="{{TEST_SCHEME}}"
bundle_id="{{BUNDLE_ID}}"
evidence="docs/quality/evidence"

action="${1:-run}"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "xcodebuild is unavailable. Install Xcode or export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer" >&2
  exit 1
fi

mkdir -p "$evidence"
# The last device of one kind on the newest runtime that serves every device, or on a runtime
# made for one device when no other has the kind. simctl's text list does not tell them apart.
newest_simulator() {
  xcrun simctl list -j devices available | python3 -c '
import json, re, sys
found = []
text = sys.stdin.read()
for runtime, devices in (json.loads(text)["devices"] if text.strip() else {}).items():
    version = re.search(r"SimRuntime\.[A-Za-z]+-(\d+)-(\d+)(-.+)?$", runtime)
    if version:
        rank = (version[3] is None, int(version[1]), int(version[2]))
        found += [(rank, device["udid"]) for device in devices if device["name"].startswith(sys.argv[1])]
found.sort(key=lambda item: item[0])
print(found[-1][1] if found else "")
' "$1"
}

# An entitlement that Xcode signs only with a development team, such as the age range's, is left
# out of the ad hoc Mac builds below. A build you sign with your team in Xcode keeps it.
mac_unsigned="{{MAC_UNSIGNED}}"
run_xcodebuild() {
  build_scheme="$1"; dest="$2"; log_file="$3"; shift 3
  unsigned=""
  [ "$dest" = "platform=macOS" ] && unsigned="$mac_unsigned"
  status=0
  python3 tools/run_limited.py --xcode --limit "${XCODE_LIMIT:-1800}" --log "$log_file" -- \
    xcodebuild -project App.xcodeproj -scheme "$build_scheme" -destination "$dest" \
    -derivedDataPath .build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO $unsigned "$@" || status=$?
  [ "$status" -ne 0 ] || return 0
  # At its limit, 124, the run has already printed its last lines.
  [ "$status" -eq 124 ] || tail -n 40 "$log_file" >&2
  echo "Failed; full log: $log_file" >&2
  exit 1
}

# An xcodebuild that exits 0 after running no test has tested nothing, so it is not a pass. XCTest ends with
# "Executed N tests" and Swift Testing with "Test run with N tests".
require_a_test_ran() {
  ran="$(grep -Eo 'Executed [0-9]+ tests?' "$2" | tail -n 1 | grep -Eo '[0-9]+' || true)"
  testing="$(grep -Eo 'Test run with [0-9]+ tests?' "$2" | tail -n 1 | grep -Eo '[0-9]+' || true)"
  if [ "$(( ${ran:-0} + ${testing:-0} ))" -eq 0 ]; then
    echo "NOT RUN on $1: xcodebuild exited 0 and ran no test, so nothing was tested. Log: $2" >&2
    exit 1
  fi
}

if [ "$action" = "ci" ]; then
  case " $devices " in
    *" mac "*)
      run_xcodebuild "$app_scheme" "platform=macOS" "$evidence/ci-mac-test.log" -skip-testing:"${app_scheme}UITests" test
      require_a_test_ran mac "$evidence/ci-mac-test.log"
      echo "macOS tests passed. Log: $evidence/ci-mac-test.log"
      ;;
  esac
  case " $devices " in
    *" iphone "*|*" ipad "*)
      run_xcodebuild "$app_scheme" "generic/platform=iOS Simulator" "$evidence/ci-ios-build.log" build-for-testing
      echo "iOS Simulator build-for-testing passed. Log: $evidence/ci-ios-build.log"
      ;;
  esac
  case " $devices " in
    *" watch "*)
      run_xcodebuild "$watch_scheme" "generic/platform=watchOS Simulator" "$evidence/ci-watch-build.log" build-for-testing
      echo "watchOS Simulator build-for-testing passed. Log: $evidence/ci-watch-build.log"
      ;;
  esac
  exit 0
fi

if [ "$action" = "shots" ]; then
  # The design board shows a phone, or a tablet when the app has no phone. Exit 3 tells
  # tools/design.py that this app has neither.
  case " $devices " in
    *" iphone "*) set -- shots iphone ;;
    *" ipad "*) set -- shots ipad ;;
    *) exit 3 ;;
  esac
fi

device="${2:-${devices%% *}}"
case " $devices " in
  *" $device "*) ;;
  *) echo "This app was generated for: $devices. Add a platform in product.json and run make update." >&2; exit 2 ;;
esac

# What each device builds, where it runs, and where the built app lands.
case "$device" in
  iphone) scheme="$app_scheme";   simulator="iPhone";      products="Debug-iphonesimulator"; app_id="$bundle_id" ;;
  ipad)   scheme="$app_scheme";   simulator="iPad";        products="Debug-iphonesimulator"; app_id="$bundle_id" ;;
  watch)  scheme="$watch_scheme"; simulator="Apple Watch"; products="Debug-watchsimulator";  app_id="$bundle_id.watchkitapp" ;;
  mac)    scheme="$app_scheme";   simulator="";            products="Debug";                 app_id="$bundle_id" ;;
esac

signing="CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO"
if [ -n "${DEVICE_ID:-}" ]; then
  destination="id=$DEVICE_ID"
  signing=""
elif [ -n "$simulator" ]; then
  id="${SIMULATOR_ID:-$(xcrun simctl list devices booted | grep -E "^ +$simulator" | grep -Eo '[0-9A-F-]{36}' | head -n 1)}"
  if [ -z "$id" ]; then
    id="$(newest_simulator "$simulator")"
    [ -n "$id" ] || { echo "No available $simulator simulator. Add one in Xcode > Settings > Components." >&2; exit 1; }
  fi
  # This boots it when it is not running, and waits until it is ready. A boot loads every core, so it
  # takes its turn with the builds and tests on this Mac, and it has a limit of ten minutes.
  mkdir -p .build
  python3 tools/run_limited.py --xcode --limit 600 --log .build/simulator-boot.log -- \
    xcrun simctl bootstatus "$id" -b \
    || { echo "The simulator $id did not start. Full log: .build/simulator-boot.log" >&2; exit 1; }
  destination="id=$id"
else
  destination="platform=macOS"
  signing="$signing $mac_unsigned"
fi

log="$evidence/$device-$action.log"
build() {
  build_scheme="$1"; shift
  run_xcodebuild "$build_scheme" "$destination" "$log" "$@"
}

case "$action" in
  test)
    [ "$scheme" = "$test_scheme" ] || { echo "The tests run in $test_scheme; pick one of its devices." >&2; exit 2; }
    # The tests run on the simulator booted above. With parallel testing on, Xcode boots a clone of it
    # instead. On a busy Mac the app in that clone waited for the test daemon and no test ever started
    # (Xcode 27.2, iOS 27.2, seen 2026-12-14). Why it waited is not known. Without a clone it has not.
    build "$scheme" -parallel-testing-enabled NO -skip-testing:"${scheme}UITests" test
    # AppTests/ScreenLock.swift skips the suites that read a protected file back while the screen is locked.
    # What those suites hold was not tested, so the run did not pass.
    locked="$(sed -n 's/^.*Suite \([A-Za-z0-9_]*\) skipped: "The screen is locked.*$/  \1/p' "$log" | sort -u)"
    if [ -n "$locked" ]; then
      printf 'NOT RUN on %s, because the screen is locked and the app cannot open its protected files:\n%s\n' "$device" "$locked" >&2
      echo "Every other test passed. Unlock the screen and run this again. Log: $log" >&2
      exit 1
    fi
    require_a_test_ran "$device" "$log"
    echo "Tests passed on $device. Log: $log"
    ;;
  perf)
    # A failed or missing measure is still recorded, as not run with its reason, so a failure here
    # goes to scripts/perf.py instead of stopping the script. RUNS sets the measured runs per test.
    # Code coverage is off, as Apple's page on performance tests says, read 2026-12-14:
    # https://developer.apple.com/documentation/xcode/writing-and-running-performance-tests
    # Parallel testing is off so the tests run on the booted simulator, not on a clone that is
    # still starting up while the measures run.
    result=".build/perf/$device-$(date -u +%Y%m%dT%H%M%SZ).xcresult"
    mkdir -p .build/perf
    status=0
    TEST_RUNNER_PERF_RUNS="${RUNS:-}" python3 tools/run_limited.py --xcode --limit "${XCODE_LIMIT:-3600}" --log "$log" -- \
      xcodebuild -project App.xcodeproj -scheme "$scheme" -destination "$destination" \
      -derivedDataPath .build -configuration Measure -only-testing:"${scheme}UITests/PerformanceTests" -resultBundlePath "$result" \
      -enableCodeCoverage NO -parallel-testing-enabled NO \
      -collect-test-diagnostics never $signing test || status=$?
    python3 scripts/perf.py --device "$device" --result "$result" --log "$log" --status "$status" --evidence "$evidence"
    ;;
  audit)
    # The audit reads the screen of an app that is running, so it needs a Simulator, and it turns Increase Contrast
    # on with simctl. Its tests fail for each issue the audit finds that no measurement disproves, and the log names each.
    case "$device" in
      iphone|ipad) ;;
      *) echo "The audit runs on iphone or ipad, not $device." >&2; exit 2 ;;
    esac
    [ -z "${DEVICE_ID:-}" ] || { echo "The audit sets Increase Contrast with simctl, so it runs on a Simulator. Unset DEVICE_ID." >&2; exit 2; }
    mkdir -p .build/audit
    # One audit run, written here and started below inside the Xcode lock, so that another run on this simulator
    # never sees the setting this one changed. It writes down the simulator's appearance and Increase Contrast,
    # sets Increase Contrast, runs the tests, and puts both back when it ends, fails, or is stopped. A run that
    # was killed outright cannot put them back, so the next run does it first.
    cat > .build/audit/run-one.sh <<'ONE'
#!/bin/sh
setting="$1"
saved=".build/audit/simulator-$AUDIT_SIMULATOR"
put_back() {
  [ -f "$saved" ] || return 0
  was="$(sed -n 's/^appearance=//p' "$saved")"
  case "$was" in light|dark) xcrun simctl ui "$AUDIT_SIMULATOR" appearance "$was" >/dev/null 2>&1 || true ;; esac
  was="$(sed -n 's/^increase_contrast=//p' "$saved")"
  case "$was" in enabled|disabled) xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast "$was" >/dev/null 2>&1 || true ;; esac
  rm -f "$saved"
}
put_back
printf 'appearance=%s\nincrease_contrast=%s\n' "$(xcrun simctl ui "$AUDIT_SIMULATOR" appearance)" "$(xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast)" > "$saved"
trap put_back EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast "$setting" || { echo "The simulator $AUDIT_SIMULATOR did not take Increase Contrast $setting." >&2; exit 1; }
[ "$(xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast)" = "$setting" ] \
  || { echo "The simulator $AUDIT_SIMULATOR does not report Increase Contrast $setting after it was set, so the audit would read the wrong setting." >&2; exit 1; }
status=0
TEST_RUNNER_AUDIT_INCREASE_CONTRAST="$setting" xcodebuild -project App.xcodeproj -scheme "$AUDIT_SCHEME" -destination "$AUDIT_DESTINATION" \
  -derivedDataPath .build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO -parallel-testing-enabled NO \
  "-only-testing:${AUDIT_SCHEME}UITests/AccessibilityAuditTests" "-only-testing:${AUDIT_SCHEME}UITests/AuditMeasurementTests" test || status=$?
exit "$status"
ONE
    export AUDIT_SIMULATOR="$id" AUDIT_SCHEME="$scheme" AUDIT_DESTINATION="$destination"
    # The tests that must run and pass, by name. The first-run questions are audited only when the app has the module.
    # The readings of contrast, growth, and clipping are tested too, so the audit never trusts an untried instrument.
    expected="AccessibilityAuditTests.testFirstScreen AccessibilityAuditTests.testSettings"
    ! grep -q MODULE_FIRST_RUN App.xcodeproj/project.pbxproj || expected="$expected AccessibilityAuditTests.testFirstRunQuestions"
    for name in $(sed -n 's/^ *func \(test[A-Za-z0-9_]*\)().*$/\1/p' AppUITests/AuditMeasurementTests.swift); do
      expected="$expected AuditMeasurementTests.$name"
    done
    audit_failed=0
    audit_started="$(date +%s)"
    : > "$log"
    part=".build/audit/$device-increase-contrast-enabled.log"
    status=0
    python3 tools/run_limited.py --xcode --limit "${XCODE_LIMIT:-3600}" --log "$part" -- sh .build/audit/run-one.sh enabled || status=$?
    { echo "==== Increase Contrast enabled ===="; cat "$part"; } >> "$log"
    # A run that exits 0 is not a pass until each of these tests passed. A suite that ran no test prints its own
    # passing line, so the line for each test is looked for by its whole name, in both of Xcode's formats:
    # Test Case '-[AppUITests.Suite testName]' passed, and Test case 'Suite.testName()' passed.
    missing=""
    for name in $expected; do
      grep -Eq "Test [Cc]ase '(-\[)?([A-Za-z0-9_]+\.)?${name%%.*}[. ]${name#*.}(\(\)|\])' passed" "$part" || missing="$missing $name"
    done
    if [ "$status" -ne 0 ]; then
      audit_failed=1
      echo "The run exited with $status." >> "$log"
    elif [ -n "$missing" ]; then
      audit_failed=1
      echo "The run exited 0 but these tests did not run and pass, so the audit did not run in full:$missing" >> "$log"
    fi
    audit_seconds="$(( $(date +%s) - audit_started ))"
    found="$(grep -c '^AUDIT ' "$log" || true)"
    disproved="$(grep -c '^DISPROVED ' "$log" || true)"
    if [ "$audit_failed" -ne 0 ]; then
      if [ "$found" -gt 0 ]; then
        grep '^AUDIT ' "$log" >&2
        echo "The audit found $found issues to fix on $device. Full log: $log" >&2
      else
        tail -n 40 "$log" >&2
        echo "The audit did not finish on $device. Full log: $log" >&2
      fi
      [ -z "$missing" ] || echo "These tests did not run and pass:$missing" >&2
      exit 1
    fi
    echo "The audit found nothing to fix on $device, in $(( audit_seconds / 60 )) minutes $(( audit_seconds % 60 )) seconds. Log: $log"
    if [ "$disproved" -gt 0 ]; then
      echo "It set aside $disproved findings, each one disproved by a measurement of that element in this run. The log has the finding and the number on each DISPROVED line."
    fi
    ;;
  shots)
    # One simulator draws every picture. Cloning it for parallel tests takes minutes.
    if [ -z "${TEST_RUNNER_DESIGN_BOARD:-}" ]; then
      echo "Run make design or make see, which say what to draw and where to put it." >&2
      exit 2
    fi
    export TEST_RUNNER_DESIGN_SHOTS=1
    if [ -n "${DOUBLE_STRINGS:-}" ] && [ -n "${id:-}" ]; then
      # The double-length look needs the app to start with NSDoubleLocalizedStrings set. An environment variable
      # did not reach the app on the iOS 27.2 simulator, and a default on the simulator does. The default is
      # removed when this run ends, so the next run draws plain words.
      xcrun simctl spawn "$id" defaults write "$app_id" NSDoubleLocalizedStrings -bool YES
      trap 'xcrun simctl spawn "$id" defaults delete "$app_id" NSDoubleLocalizedStrings >/dev/null 2>&1' EXIT
    fi
    build "$scheme" -parallel-testing-enabled NO "-only-testing:${test_scheme}Tests/DesignShots" test
    echo "Drew the screenshots. Log: $log"
    ;;
  run)
    build "$scheme" build
    file="$scheme"; [ "$scheme" = "$app_scheme" ] && file="$app_file"
    app=".build/Build/Products/$products/$file.app"
    if [ -n "$simulator" ]; then
      xcrun simctl install "$id" "$app"
      xcrun simctl launch "$id" "$app_id" >/dev/null
      sleep 2
      xcrun simctl io "$id" screenshot "$evidence/$device-launch.png" >/dev/null 2>&1
      echo "Launched on $simulator simulator $id. Screenshot: $evidence/$device-launch.png"
    else
      open "$app"
      echo "Launched $app"
    fi
    ;;
  *)
    echo "usage: scripts/run.sh [run|test|perf|audit|ci|shots] [$(echo "$devices" | tr ' ' '|')]" >&2
    exit 2
    ;;
esac
