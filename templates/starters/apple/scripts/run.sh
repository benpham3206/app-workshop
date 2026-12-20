#!/bin/sh
# Build and launch the app on one device, or run its tests there.
#
#   scripts/run.sh run  [iphone|ipad|mac|watch]    ON=device runs it on a real iPhone, iPad, or Watch
#   scripts/run.sh build [iphone|ipad|mac|watch] [Debug|Measure]
#   scripts/run.sh test [iphone|ipad|mac|watch]
#   scripts/run.sh perf [iphone|ipad|mac|watch]
#   scripts/run.sh readings [iphone|ipad]
#   scripts/run.sh audit [iphone|ipad]
#   scripts/run.sh ci
#   scripts/run.sh shots
#
# With no device, the first one this app was generated for is used. `test` runs the unit tests;
# `perf` runs the measures in AppUITests on the Measure build and scripts/perf.py records them.
#
# `readings` draws every screen in AppTests/Screens.swift with the iOS runtime, boots no simulator, and reads each text:
# its contrast, whether it is whole, and whether it grows. `audit` does the same, and beside it runs Apple's
# accessibility audit on the first screen, every part of Settings, and the first-run questions, on an
# iPhone or iPad Simulator, with Increase Contrast on, and puts the simulator's appearance and Increase
# Contrast back as it found them. It also runs the tests of its own measurements. It passes only when each screen was
# audited in each look and each of those tests passed, by name. AUDIT_SCREENS=start audits the first-run questions and the
# first screen alone, and AUDIT_SCREENS=settings audits Settings alone and leaves the readings out, so that two machines can
# share the work. Set AUDIT_READINGS=1 to include the readings with AUDIT_SCREENS=settings. Set TEST_RUNNER_AUDIT_PICTURES
# to a folder to keep a picture of each screen the audit read.
#
# `build` builds the app and its tests and runs nothing. With BUILT=1, `test`, `audit`, `readings`, `shots`, and `perf` then
# run what it built, and they refuse when a source file has changed since.
# `ci` runs native macOS unit tests when enabled and builds iOS/watchOS targets, the UI tests
# included, without booting a Simulator. Evidence goes to
# docs/quality/evidence/. `shots` draws the pictures that `make design`
# and `make see` ask for. Set SIMULATOR_ID to pick a simulator. Otherwise a booted one of the right kind
# is used, then one on the newest runtime that serves every device. A runtime made for one
# device, such as iOS-27-2-iPhone19-4 for iPhone Duo, is the last choice. If Xcode is not the active
# developer directory, set DEVELOPER_DIR to its Contents/Developer.
#
# `run` with ON=device, or with DEVICE_ID set to a device's id from `make devices`, builds for that device, signs the build
# with your team, installs it with devicectl, and launches it. No simulator starts, and Xcode is asked to `build` the app, not to
# build-for-testing, and it keeps what it built in .build, so a second run reuses it. With one ready device of the kind it is
# used; with several, set DEVICE_ID. The team comes from DEVELOPMENT_TEAM in the environment, then in Local.xcconfig, which
# git must ignore, so that no team id is ever committed (scripts/devices.py team). Xcode may make the profile
# (-allowProvisioningUpdates). It may add the device to your team only with REGISTER_DEVICE=1, because a team may register 100
# devices of a product family in a membership year (developer.apple.com/help/account/devices/devices-overview, read 2026-12-15).
# Each failure ends in one line that says what to do, after the tool's own error. The logs go to .build/device, which git
# ignores, because they name the device. For every other action, DEVICE_ID still means what it did.
#
# Each build and test goes through tools/run_limited.py. It prints a progress line every 30 seconds,
# waits while another run of this script on this Mac is using Xcode, and at its limit stops with the
# last lines and the process list. XCODE_LIMIT sets the limit in seconds: 1800 for a build or the
# unit tests, 3600 for perf, and 900 for the audit.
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
test_spec=""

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

# Set when `run` builds for a device.
on_device=""
device_name=""

# An entitlement that Xcode signs only with a development team, such as the age range's, is left
# out of the ad hoc Mac builds below. A build you sign with your team in Xcode keeps it.
mac_unsigned="{{MAC_UNSIGNED}}"
run_xcodebuild() {
  build_scheme="$1"; dest="$2"; log_file="$3"; shift 3
  if [ -n "${test_spec:-}" ]; then
    set -- -xctestrun "$test_spec" -destination "$dest" "$@"
  else
    if [ -n "$on_device" ]; then
      set -- -allowProvisioningUpdates \
        ${REGISTER_DEVICE:+"-allowProvisioningDeviceRegistration"} ${team:+"DEVELOPMENT_TEAM=$team"} "$@"
    else
      if [ "$dest" = "platform=macOS" ]; then
        set -- ${mac_unsigned:+"$mac_unsigned"} "$@"
      fi
      set -- CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO "$@"
    fi
    # One compilation cache for every app on this Mac, the one Xcode itself keeps, so an app built here and in Xcode, or
    # two apps that share starter files, compile each file once.
    set -- -project App.xcodeproj -scheme "$build_scheme" -destination "$dest" -derivedDataPath .build \
      COMPILATION_CACHE_CAS_PATH="$HOME/Library/Developer/Xcode/DerivedData/CompilationCache.noindex" "$@"
  fi
  status=0
  python3 tools/run_limited.py --xcode --limit "${XCODE_LIMIT:-1800}" --log "$log_file" -- \
    xcodebuild "$@" || status=$?
  if [ "$status" -eq 0 ] && [ "$action" = ci ] && grep -q 'to type-check (limit: ' "$log_file"; then
    # A Debug build warns on an expression that takes over 200 ms to type-check. Every build pays it, so CI stops on it.
    grep 'to type-check (limit: ' "$log_file" | sort -u >&2
    echo "Slow to compile: split the expression above, or give it types, until it builds under 200 ms." >&2
    exit 1
  fi
  [ "$status" -ne 0 ] || return 0
  # At its limit, 124, the run has already printed its last lines.
  [ "$status" -eq 124 ] || tail -n 40 "$log_file" >&2
  [ -z "$on_device" ] || device_hint build "$log_file"
  echo "Failed; full log: $log_file" >&2
  exit 1
}

# One line that says what to do about a failure of a device run, after the tool's own error has been printed. $1 is the
# step, build, install, or launch, and $2 its log. Each pattern is wording that Xcode 27.3 holds in its own frameworks
# (IDEFoundation, DVTPortal, and CoreDevice, read 2026-12-15). Not confirmed: which of them devicectl prints when it cannot
# launch an app that the device does not trust yet. A failure that matches none still gets a line that names both.
device_hint() {
  if grep -Eq 'No Accounts|Add a new account in Accounts settings' "$2"; then
    echo "Xcode has no Apple account. Add yours in Xcode > Settings > Accounts, then run this again." >&2
  elif grep -Eq 'requires a development team' "$2"; then
    echo "Xcode found no signing team. Put DEVELOPMENT_TEAM = <your Team ID> in Local.xcconfig, or export DEVELOPMENT_TEAM, and run this again." >&2
  elif grep -Eq "doesn't include the currently selected device" "$2"; then
    echo "The profile does not cover $device_name. Run again with REGISTER_DEVICE=1 to add it to your team, which uses one of its 100 devices for each product family in a membership year, or add it in Xcode > Window > Devices and Simulators." >&2
  elif grep -Eq 'Failed Registering Bundle Identifier|cannot be registered to your development team' "$2"; then
    echo "Your team cannot register this bundle identifier, because it is taken. Choose another one, and run make update." >&2
  elif grep -Eq 'development teams?, including|Your development team, .* does not support|do not support the .* capability' "$2"; then
    echo "Your team does not support a capability this app uses; a free Personal Team supports fewer than a paid one. Xcode names it in the log: take it out, or sign with a paid team." >&2
  elif grep -Eq 'No profiles for' "$2"; then
    echo "Xcode found no provisioning profile for this app. It needs your Apple ID under Xcode > Settings > Accounts to make one." >&2
  elif grep -Eq 'Developer Mode is turned off|Turn on Developer Mode' "$2"; then
    echo "Developer Mode is off on $device_name. Turn it on in Settings > Privacy & Security > Developer Mode, restart it, and run this again." >&2
  elif grep -Eqi 'the device is locked|Unlock the device' "$2"; then
    echo "$device_name is locked. Unlock it, and run this again." >&2
  elif grep -Eq 'Developer App [Cc]ertificate is not trusted|not been explicitly trusted|invalid code signature, inadequate entitlements' "$2"; then
    echo "$device_name does not trust this developer yet. On it, open Settings > General > VPN & Device Management, choose your developer app, and tap Trust. Then run this again." >&2
  elif [ "$1" = build ]; then
    echo "The build for $device_name did not finish. Xcode's reason is in the log." >&2
  else
    echo "The $1 on $device_name failed. Unlock it, and check that it trusts this developer under Settings > General > VPN & Device Management. Then run this again." >&2
  fi
}

# An xcodebuild that exits 0 after running no test has tested nothing, so it is not a pass. XCTest ends with
# "Executed N tests" and Swift Testing with "Test run with N tests". Xcode 27.3 prints neither, only a line for each test
# that ends ("Test case '...' passed on ..."), so those lines count too.
require_a_test_ran() {
  ran="$(grep -Eo 'Executed [0-9]+ tests?' "$2" | tail -n 1 | grep -Eo '[0-9]+' || true)"
  testing="$(grep -Eo 'Test run with [0-9]+ tests?' "$2" | tail -n 1 | grep -Eo '[0-9]+' || true)"
  cases="$(grep -Ec "^Test case '.*' (passed|failed)" "$2" || true)"
  if [ "$(( ${ran:-0} + ${testing:-0} + ${cases:-0} ))" -eq 0 ]; then
    echo "NOT RUN on $1: xcodebuild exited 0 and ran no test, so nothing was tested. Log: $2" >&2
    exit 1
  fi
}

# What the app and its tests are built from, in one line. `build` writes it down, and BUILT=1 compares it, so a run never
# tests an older build than the files it is asked about.
sources() {
  find App AppTests AppUITests Shared Watch Widgets App.xcodeproj/project.pbxproj App.entitlements -type f -print0 2>/dev/null \
    | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-64
}
require_a_build() {
  [ -n "${BUILT:-}" ] || return 0
  if [ "$(cat ".build/built-$1-$2" 2>/dev/null)" != "$(sources)" ]; then
    echo "BUILT=1 was set, and .build does not hold a $2 build of these files for $1. Run scripts/run.sh build $1 $2 first." >&2
    exit 1
  fi
}
testing='test'
[ -z "${BUILT:-}" ] || testing=test-without-building

if [ "$action" = "ci" ]; then
  if [ -z "${devices# }" ]; then
    echo "NOT RUN: this app names no device to build for, so ci checked nothing." >&2
    exit 1
  fi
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

if [ "$action" = "readings" ]; then
  # The readings draw what an iPhone or an iPad shows, the iPhone when the app has both.
  case " $devices " in
    *" iphone "*) set -- readings "${2:-iphone}" ;;
    *" ipad "*) set -- readings "${2:-ipad}" ;;
  esac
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

# `run` on a real device: ON=device, or a DEVICE_ID. devicectl says which devices this Mac can reach and whether each is
# ready, before anything is built. Every other action keeps its simulator, and what DEVICE_ID meant to it.
case "${ON:-}" in
  ""|simulator) ;;
  device) on_device=1 ;;
  *) echo "ON is device or simulator, not ${ON}." >&2; exit 2 ;;
esac
if [ "$action" = run ] && [ -n "${DEVICE_ID:-}" ]; then
  [ "${ON:-}" != simulator ] || { echo "DEVICE_ID names a device, and ON=simulator says not to use one. Drop one of them." >&2; exit 2; }
  on_device=1
fi
if [ -n "$on_device" ] && [ "$action" != run ]; then
  echo "ON=device is for run, which builds, installs, and launches. $action does not take it." >&2
  exit 2
fi
if [ -n "$on_device" ]; then
  kind="${2:-}"
  [ -n "$kind" ] || [ -n "${DEVICE_ID:-}" ] || kind="${devices%% *}"
  picked="$(python3 scripts/devices.py pick --kind "$kind" --id "${DEVICE_ID:-}")" || exit "$?"
  DEVICE_ID="$(printf '%s\n' "$picked" | cut -f1)"
  device_name="$(printf '%s\n' "$picked" | cut -f3)"
  set -- "$action" "$(printf '%s\n' "$picked" | cut -f2)"
fi

device="${2:-${devices%% *}}"
case " $devices " in
  *" $device "*) ;;
  *) echo "This app was generated for: $devices. Add a platform in product.json and run make update." >&2; exit 2 ;;
esac

if [ -n "$on_device" ]; then
  team="$(python3 scripts/devices.py team)" || exit "$?"
fi

# What each device builds, where it runs, and where the built app lands.
case "$device" in
  iphone) scheme="$app_scheme";   simulator="iPhone";      products="Debug-iphonesimulator"; app_id="$bundle_id" ;;
  ipad)   scheme="$app_scheme";   simulator="iPad";        products="Debug-iphonesimulator"; app_id="$bundle_id" ;;
  watch)  scheme="$watch_scheme"; simulator="Apple Watch"; products="Debug-watchsimulator";  app_id="$bundle_id.watchkitapp" ;;
  mac)    scheme="$app_scheme";   simulator="";            products="Debug";                 app_id="$bundle_id" ;;
esac

# A device takes the build for its own SDK, and not the simulator's.
if [ -n "$on_device" ]; then
  case "$device" in
    watch) products="Debug-watchos" ;;
    *) products="Debug-iphoneos" ;;
  esac
fi

# Names each thing that no picture could decide. Apple's audit covers some screens and not all.
say_what_was_left() {
  left="$(grep -c '^LEFT ' "$evidence/$device-readings.log" || true)"
  [ "$left" -gt 0 ] || return 0
  grep '^LEFT ' "$evidence/$device-readings.log"
  echo "No picture could decide the $left above. Apple's audit reads the first-run questions, the first screen, and Settings. On any other screen, look at it yourself."
}

# Builds the app and every test, and reads the pictures of each screen. It needs a simulator's runtime and boots none.
read_screens() {
  case "$device" in
    iphone|ipad) ;;
    *) echo "The readings draw an iPhone or an iPad, not $device." >&2; exit 2 ;;
  esac
  [ -n "$id" ] || { echo "No available $simulator simulator, so there is no iOS runtime to draw with. Add one in Xcode > Settings > Components." >&2; exit 1; }
  readings_log="$evidence/$device-readings.log"
  status=0
  python3 tools/run_limited.py --limit 600 --log "$readings_log" -- \
    sh scripts/readings.sh read "$PWD/.build/Build/Products/$products/$app_file.app" \
    "$PWD/.build/Build/Products/$products/$app_file.app/PlugIns/${test_scheme}Tests.xctest/${test_scheme}Tests" "$id" "$device" || status=$?
  return "$status"
}

if [ "$action" = "build" ] && [ "${XCODE_BUILD_GENERIC:-}" = 1 ]; then
  destination="generic/platform=iOS Simulator"
elif [ "$action" = "readings" ] || { [ "$action" = "build" ] && [ -z "${DEVICE_ID:-}" ]; }; then
  id="${SIMULATOR_ID:-}"
  [ -n "$id" ] || [ -z "$simulator" ] || id="$(newest_simulator "$simulator")"
  destination="id=$id"
  [ -n "$simulator" ] || destination="platform=macOS"
elif [ -n "${DEVICE_ID:-}" ]; then
  destination="id=$DEVICE_ID"
elif [ -n "$simulator" ]; then
  id="${SIMULATOR_ID:-$(xcrun simctl list devices booted | grep -E "^ +$simulator" | grep -Eo '[0-9A-F-]{36}' | head -n 1)}"
  if [ -z "$id" ]; then
    id="$(newest_simulator "$simulator")"
    [ -n "$id" ] || { echo "No available $simulator simulator. Add one in Xcode > Settings > Components." >&2; exit 1; }
  fi
  # The factory checks have already waited for this simulator in their lane. A second bootstatus
  # can stall even when that simulator is ready.
  if [ "$id" != "${BOOTED_SIMULATOR_ID:-}" ]; then
    mkdir -p .build
    python3 tools/run_limited.py --xcode --limit 600 --log .build/simulator-boot.log -- \
      xcrun simctl bootstatus "$id" -b \
      || { echo "The simulator $id did not start. Full log: .build/simulator-boot.log" >&2; exit 1; }
  fi
  destination="id=$id"
else
  destination="platform=macOS"
fi

log="$evidence/$device-$action.log"
# A device run's logs name the device, and Xcode's may name whoever signs, so they stay in .build, which git ignores, and not
# in the evidence folder that a project commits.
if [ -n "$on_device" ]; then mkdir -p .build/device; log=".build/device/$device-$action.log"; fi
build() {
  build_scheme="$1"; shift
  run_xcodebuild "$build_scheme" "$destination" "$log" "$@"
}

# The iPhone check has one fresh Debug build. Its test specification can launch the bundles directly, without rereading
# the project for the unit tests, design board, and two sets of state pictures. A builder's .build can hold other builds.
use_built_test_spec() {
  [ "$device" = iphone ] && [ -n "${XCODE_CHECKS_RUN:-}" ] && [ -n "${BUILT:-}" ] || return 0
  set -- .build/Build/Products/"${scheme}"*.xctestrun
  if [ "$#" -eq 1 ] && [ -f "$1" ]; then test_spec="$1"; fi
}

prepare_readings() {
  python3 tools/run_limited.py --xcode --limit 600 -- sh scripts/readings.sh tools
}

build_to_read() {
  require_a_build "$device" Debug
  [ -n "${BUILT:-}" ] || run_xcodebuild "$scheme" "$destination" "$evidence/$device-build.log" build-for-testing
}

case "$action" in
  build)
    configuration="${3:-Debug}"
    rm -f ".build/built-$device-$configuration"
    # What is being built is written down before the build, so a file changed during it does not count as built.
    built="$(sources)"
    [ "${READINGS_BEFORE_BUILD:-}" != 1 ] || prepare_readings
    run_xcodebuild "$scheme" "$destination" "$evidence/$device-build.log" -configuration "$configuration" build-for-testing
    printf '%s\n' "$built" > ".build/built-$device-$configuration"
    echo "Built the app and its tests for $device, $configuration."
    ;;
  readings)
    prepare_readings
    build_to_read
    status=0
    read_screens || status=$?
    grep '^OCR ' "$readings_log" || true
    tail -n 1 "$readings_log"
    case "$status" in
      0) say_what_was_left; echo "The readings found nothing to fix on $device. Log: $readings_log" ;;
      1) grep '^AUDIT ' "$readings_log" >&2; echo "The readings found text that a person cannot read on $device. Log: $readings_log" >&2; exit 1 ;;
      *) tail -n 40 "$readings_log" >&2; echo "The readings did not finish on $device, so they say nothing. Log: $readings_log" >&2; exit 1 ;;
    esac
    ;;
  test)
    [ "$scheme" = "$test_scheme" ] || { echo "The tests run in $test_scheme; pick one of its devices." >&2; exit 2; }
    # The tests run on the simulator booted above. With parallel testing on, Xcode boots a clone of it
    # instead. On a busy Mac the app in that clone waited for the test daemon and no test ever started
    # (Xcode 27.2, iOS 27.2, seen 2026-12-14). Why it waited is not known. Without a clone it has not.
    require_a_build "$device" Debug
    use_built_test_spec
    set -- -parallel-testing-enabled NO -skip-testing:"${scheme}UITests" "$testing"
    if [ -n "${XCODE_CHECKS_RUN:-}" ]; then
      set -- -collect-test-diagnostics never "$@"
      if [ "$device" = mac ]; then
        # The factory's Mac test has no editor to read the index.
        set -- -showBuildTimingSummary COMPILER_INDEX_STORE_ENABLE=NO "$@"
      fi
    fi
    build "$scheme" "$@"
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
    require_a_build "$device" Measure
    status=0
    set --
    if [ -z "${DEVICE_ID:-}" ]; then
      if [ "$destination" = "platform=macOS" ]; then
        set -- ${mac_unsigned:+"$mac_unsigned"}
      fi
      set -- CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO "$@"
    fi
    TEST_RUNNER_PERF_RUNS="${RUNS:-}" python3 tools/run_limited.py --xcode --limit "${XCODE_LIMIT:-3600}" --log "$log" -- \
      xcodebuild -project App.xcodeproj -scheme "$scheme" -destination "$destination" \
      -derivedDataPath .build -configuration Measure -only-testing:"${scheme}UITests/PerformanceTests" -resultBundlePath "$result" \
      -enableCodeCoverage NO -parallel-testing-enabled NO \
      -collect-test-diagnostics never "$@" "$testing" || status=$?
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
    case "${AUDIT_SCREENS:-}" in
      ""|start|settings) ;;
      *) echo "AUDIT_SCREENS is start or settings, or not set. It is ${AUDIT_SCREENS}." >&2; exit 2 ;;
    esac
    audit_started="$(date +%s)"
    if [ "${AUDIT_SCREENS:-}" != settings ] || [ "${AUDIT_READINGS:-}" = 1 ]; then
      prepare_readings
    fi
    build_to_read
    # One audit run, written here and started below inside the Xcode lock, so that another run on this simulator
    # never sees the setting this one changed. It writes down the simulator's appearance and Increase Contrast,
    # sets Increase Contrast, runs the tests, and puts both back when it ends, fails, or is stopped. A run that
    # was killed outright cannot put them back, so the next use of that simulator does it first. The note lives in
    # the user's cache, a file for each simulator, because .build is the run's own folder and a clean removes it.
    cat > .build/audit/run-one.sh <<'ONE'
#!/bin/sh
setting="$1"
saved="${XDG_CACHE_HOME:-$HOME/.cache}/simulator-ui-state/$AUDIT_SIMULATOR"
mkdir -p "$(dirname "$saved")"
put_back() {
  [ -f "$saved" ] || return 0
  kept=0
  was="$(sed -n 's/^appearance=//p' "$saved")"
  case "$was" in light|dark) xcrun simctl ui "$AUDIT_SIMULATOR" appearance "$was" >/dev/null 2>&1 || kept=1 ;; esac
  was="$(sed -n 's/^increase_contrast=//p' "$saved")"
  case "$was" in enabled|disabled) xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast "$was" >/dev/null 2>&1 || kept=1 ;; esac
  [ "$kept" = 0 ] || { echo "The simulator $AUDIT_SIMULATOR did not take its appearance and Increase Contrast back. $saved keeps what they were, and the next run tries again." >&2; return 1; }
  rm -f "$saved"
}
put_back || exit 1
printf 'appearance=%s\nincrease_contrast=%s\n' "$(xcrun simctl ui "$AUDIT_SIMULATOR" appearance)" "$(xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast)" > "$saved"
# A run that passed and could not put them back did not end well, and one that failed keeps its own status.
trap 'ended=$?; put_back || [ "$ended" != 0 ] || ended=1; exit "$ended"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
# A test can change the appearance only after simctl has. On a new simulator whose first change came from a test, no app
# turned dark until the simulator was restarted (iOS 27.2, 2026-12-15: three of three, and none of five set here first).
for appearance in dark light; do xcrun simctl ui "$AUDIT_SIMULATOR" appearance "$appearance" || exit 1; done
xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast "$setting" || { echo "The simulator $AUDIT_SIMULATOR did not take Increase Contrast $setting." >&2; exit 1; }
[ "$(xcrun simctl ui "$AUDIT_SIMULATOR" increase_contrast)" = "$setting" ] \
  || { echo "The simulator $AUDIT_SIMULATOR does not report Increase Contrast $setting after it was set, so the audit would read the wrong setting." >&2; exit 1; }
status=0
# Xcode's own diagnostics of a failed test took four minutes on GitHub's runner on 2026-12-15, and no one reads them here.
date -u '+XCODE START %Y-%m-%dT%H:%M:%SZ'
motion_token="$(uuidgen)" || exit 1
TEST_RUNNER_AUDIT_MOTION_TOKEN="$motion_token" TEST_RUNNER_AUDIT_INCREASE_CONTRAST="$setting" TEST_RUNNER_AUDIT_SCREENS="${AUDIT_SCREENS:-}" \
  python3 tools/run_limited.py --limit "${XCODE_LIMIT:-900}" -- \
  xcodebuild -project App.xcodeproj -scheme "$AUDIT_SCHEME" -destination "$AUDIT_DESTINATION" \
  -derivedDataPath .build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO -parallel-testing-enabled NO -collect-test-diagnostics never \
  "-only-testing:${AUDIT_SCHEME}UITests/AccessibilityAuditTests" ${AUDIT_MEASUREMENTS:+"$AUDIT_MEASUREMENTS"} test-without-building || status=$?
container="$(xcrun simctl get_app_container "$AUDIT_SIMULATOR" "$AUDIT_APP_ID" data)" || exit 1
motion="$container/tmp/motion-$motion_token.log"
if [ -r "$motion" ]; then
  cat "$motion"
  if grep -q '^MOTION JUMP\.' "$motion" || ! grep -q '^MOTION WATCH sampled ' "$motion"; then
    status=1
  fi
  rm -f "$motion"
else
  echo "The motion watcher did not record any frames."
  status=1
fi
exit "$status"
ONE
    # The tests that must run and pass, by name. The measurements of contrast, growth, and clipping are tested too, so the
    # audit never trusts an untried instrument.
    # The workshop runs these tests with the planted faults. A builder's full or first-screen audit runs them itself.
    expected="AccessibilityAuditTests.testEveryScreen"
    measurements="-only-testing:${scheme}UITests/AuditMeasurementTests"
    case "${AUDIT_MEASUREMENT_TESTS:-}" in
      0) measurements="" ;;
      1) ;;
      "") [ "${AUDIT_SCREENS:-}" != settings ] || measurements="" ;;
      *) echo "AUDIT_MEASUREMENT_TESTS is 0 or 1, or not set." >&2; exit 2 ;;
    esac
    if [ -n "$measurements" ]; then
      names="$(sed -n 's/^ *func \(test[A-Za-z0-9_]*\)().*$/\1/p' AppUITests/AuditMeasurementTests.swift)"
      while IFS= read -r name; do
        [ -z "$name" ] || expected="$expected AuditMeasurementTests.$name"
      done <<NAMES
$names
NAMES
    fi
    # The screens that must have been audited, in each look: each first-run question, the first screen, and Settings.
    screens=""
    if [ "${AUDIT_SCREENS:-}" != settings ]; then
      questions=0
      ! grep -q MODULE_FIRST_RUN App.xcodeproj/project.pbxproj || questions="$(grep -c '^ *FirstRunQuestion($' App/FirstRunQuestions.swift || true)"
      number=1
      while [ "$number" -le "$questions" ]; do screens="${screens}first-run question $number|"; number=$((number + 1)); done
      screens="${screens}the first screen|"
    fi
    [ "${AUDIT_SCREENS:-}" = start ] || screens="${screens}Settings part 1|"
    looks="light|light, largest text|"
    ! grep -q 'drawsDark = true' AppUITests/AccessibilityAuditTests.swift || looks="${looks}dark|dark, largest text|"
    # The pictures are read on this Mac while the simulator is busy with the audit.
    export AUDIT_SIMULATOR="$id" AUDIT_APP_ID="$app_id" AUDIT_SCHEME="$scheme" AUDIT_DESTINATION="$destination" AUDIT_MEASUREMENTS="$measurements"
    audit_failed=0
    rm -f .build/audit/readings.status
    reading=""
    if [ "${AUDIT_SCREENS:-}" != settings ] || [ "${AUDIT_READINGS:-}" = 1 ]; then
      ( status=0; read_screens > .build/audit/readings.out 2>&1 || status=$?; echo "$status" > .build/audit/readings.status ) &
      reading=$!
    fi
    : > "$log"
    part=".build/audit/$device-increase-contrast-enabled.log"
    status=0
    python3 tools/run_limited.py --xcode --limit "${XCODE_LIMIT:-900}" --log "$part" -- sh .build/audit/run-one.sh enabled || status=$?
    { echo "==== Increase Contrast enabled ===="; cat "$part"; } >> "$log"
    grep '^XCODE RETRY:' "$part" || true
    # A run that exits 0 is not a pass until each of these tests passed. A suite that ran no test prints its own
    # passing line, so the line for each test is looked for by its whole name, in both of Xcode's formats:
    # Test Case '-[AppUITests.Suite testName]' passed, and Test case 'Suite.testName()' passed.
    missing=""
    for name in $expected; do
      grep -Eq "Test [Cc]ase '(-\[)?([A-Za-z0-9_]+\.)?${name%%.*}[. ]${name#*.}(\(\)|\])' passed" "$part" || missing="$missing $name"
    done
    unread=""
    old_ifs="$IFS"; IFS='|'
    for screen in $screens; do
      for look in $looks; do
        grep -Fq "AUDITED $screen, $look, Increase Contrast on in " "$part" || unread="$unread$screen in $look. "
      done
    done
    IFS="$old_ifs"
    readings_status=0
    if [ -n "$reading" ]; then
      wait "$reading" || true
      readings_status="$(cat .build/audit/readings.status 2>/dev/null || echo 3)"
      { echo "==== Readings of every screen in AppTests/Screens.swift ===="; cat "$evidence/$device-readings.log"; } >> "$log"
      grep -E '^(OCR |NOT READ:)' "$evidence/$device-readings.log" || true
    fi
    if [ "$readings_status" -ne 0 ]; then
      audit_failed=1
      [ "$readings_status" -eq 1 ] || { cat .build/audit/readings.out; echo "The readings did not finish, so they say nothing."; } >> "$log"
    fi
    if [ "$status" -ne 0 ]; then
      audit_failed=1
      echo "The run exited with $status." >> "$log"
    elif [ -n "$unread" ]; then
      audit_failed=1
      echo "The run exited 0 but these screens were not audited: $unread" >> "$log"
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
        grep -E '^MOTION |^The motion watcher did not record any frames\.' "$part" >&2 || true
        echo "The audit found $found issues to fix on $device. Full log: $log" >&2
      else
        tail -n 40 "$log" >&2
        # The readings come after the audit in the log, so its last lines can hold none of the audit's own errors.
        grep ': error: ' "$part" >&2 || true
        echo "The audit did not finish on $device. Full log: $log" >&2
      fi
      [ -z "$missing" ] || echo "These tests did not run and pass:$missing" >&2
      [ -z "$unread" ] || echo "These screens were not audited: $unread" >&2
      [ "$readings_status" -le 1 ] || echo "The readings of the screens did not finish." >&2
      exit 1
    fi
    [ -z "$reading" ] || { grep '^READ ' "$evidence/$device-readings.log"; say_what_was_left; }
    echo "The audit found nothing to fix on $device, in $(( audit_seconds / 60 )) minutes $(( audit_seconds % 60 )) seconds. Log: $log"
    case "${AUDIT_SCREENS:-}" in
      start) echo "Apple's audit read the first-run questions and the first screen. It did NOT read Settings. Run it with AUDIT_SCREENS=settings too." ;;
      settings)
        echo "Apple's audit read Settings. Run it with AUDIT_SCREENS=start for the first-run questions, the first screen, and the tests of the measurements."
        [ -n "$reading" ] || echo "The Settings audit left the readings out."
        ;;
    esac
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
    require_a_build "$device" Debug
    use_built_test_spec
    build "$scheme" -parallel-testing-enabled NO "-only-testing:${test_scheme}Tests/DesignShots" "$testing"
    echo "Drew the screenshots. Log: $log"
    ;;
  run)
    build "$scheme" build
    file="$scheme"; [ "$scheme" = "$app_scheme" ] && file="$app_file"
    app=".build/Build/Products/$products/$file.app"
    if [ -n "$on_device" ]; then
      [ -d "$app" ] || { echo "The build finished and left no app at $app, so there is nothing to install." >&2; exit 1; }
      # devicectl, not simctl: simctl knows simulators only. The install needs the screen unlocked, and on a free team the
      # first launch needs the developer trusted in Settings. Neither starts Xcode, so neither waits for its turn.
      for step in install launch; do
        step_log=".build/device/$device-$step.log"
        if [ "$step" = install ]; then
          step_limit=600
          set -- xcrun devicectl device install app --device "$DEVICE_ID" --timeout 600 "$app"
        else
          step_limit=120
          # devicectl says --terminate-existing is not supported on every platform, and a Watch is not confirmed, so it has none.
          ending="--terminate-existing"; [ "$device" != watch ] || ending=""
          set -- xcrun devicectl device process launch --device "$DEVICE_ID" --timeout 90 $ending "$app_id"
        fi
        status=0
        python3 tools/run_limited.py --limit "$step_limit" --log "$step_log" -- "$@" || status=$?
        if [ "$status" -ne 0 ]; then
          [ "$status" -eq 124 ] || tail -n 40 "$step_log" >&2
          device_hint "$step" "$step_log"
          echo "Failed; full log: $step_log" >&2
          exit 1
        fi
      done
      echo "Launched $app_id on $device_name. Its logs are in .build/device/."
    elif [ -n "$simulator" ]; then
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
    echo "usage: scripts/run.sh [run|build|test|readings|perf|audit|ci|shots] [$(echo "$devices" | tr ' ' '|')]" >&2
    exit 2
    ;;
esac
