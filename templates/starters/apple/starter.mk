# Added by the starter. The planning targets live in Makefile.
# DEVICE is one of the devices this app was generated for: iphone, ipad, mac, or watch.
.PHONY: run build test see readings audit perf ci-test icon-preview format lint devices
-include articles.mk
PYTHON ?= python3
DEVICE ?=
# For perf: RUNS is the measured runs per measure (XCTest's default is 5), and STRICT=1 fails on a
# change past the margin the two records' spread supports.
RUNS ?=
STRICT ?=
# For run: ON=device builds, installs, and launches on a real iPhone, iPad, or Apple Watch, and REGISTER_DEVICE=1 lets Xcode add
# that device to your team.
ON ?=
REGISTER_DEVICE ?=

# Build it and open it in the simulator. `make run DEVICE=ipad ON=device` puts it on your iPad instead, signed with your team:
# DEVELOPMENT_TEAM in your shell, or in Local.xcconfig, which git ignores. With several devices of a kind, add DEVICE_ID=<id from
# `make devices`>. No simulator starts, Xcode builds the app and not build-for-testing, and a second run reuses what the first built.
run:
	ON="$(ON)" REGISTER_DEVICE="$(REGISTER_DEVICE)" ./scripts/run.sh run $(DEVICE)

# The iPhones, iPads, and Apple Watches this Mac can reach, with each one's id, how it is connected, and what is missing if it is
# not ready: it does not trust this Mac, Developer Mode is off, or it cannot be reached. It also says whether a signing team is set.
devices:
	$(PYTHON) scripts/devices.py list

test:
	./scripts/run.sh test $(DEVICE)

# The app and its tests, built and not run. With BUILT=1 the targets below then run that build, and refuse when a source
# file has changed since. CONFIGURATION=Measure builds what `perf` runs.
build:
	./scripts/run.sh build $(or $(DEVICE),"") $(CONFIGURATION)

# Look at your own work before you call it done. Draws each state the app's tests can build, in
# light, dark, and the largest text size, on a simulator, into .build/see/index.html.
see:
	$(PYTHON) tools/design.py see

# Whether a person can read every text of every screen in AppTests/Screens.swift: its contrast, whether any of it is cut
# off, and whether it grows with the text size, in light and dark, at the default text size and the largest, with Increase
# Contrast on. It draws the screens with the iOS runtime and boots no simulator, so it takes seconds. Add your screens there.
readings:
	./scripts/run.sh readings $(DEVICE)

# The readings, and beside them Apple's accessibility audit on the first screen, every part of Settings, and the first-run
# questions, on an iPhone or iPad Simulator, with Increase Contrast on, at the default text size and the largest. The
# readings measure every text. Apple's audit sees what pictures do not show: an element that cannot be found, hit, or
# named, and what lies on glass. A finding passes only if the element is fixed, exempt by a page named in
# the test, or disproved by a measurement of that element in this run: its contrast from its pixels, its growth
# between the two sizes, or its words read by Vision. The log in docs/quality/evidence/ names each finding and each
# number, and the simulator's settings are put back.
audit:
	./scripts/run.sh audit $(DEVICE)

# Launch, launch to the first result, a scroll down a long list, and the memory it used, on the
# optimized Measure build. Writes a record to docs/quality/evidence/ and compares it with the last
# record for the same device. docs/quality/TEST-MATRIX.md says what a record proves.
perf:
	RUNS="$(RUNS)" STRICT="$(STRICT)" ./scripts/run.sh perf $(DEVICE)

ci-test:
	./scripts/run.sh ci

# The Swift against .swift-format, which is yours to change. `make check` runs the structure check,
# then lint. `make format` rewrites the files.
check: lint

lint:
	$(JSON_QUIET)./scripts/format.sh lint$(if $(filter 1,$(JSON)), >&2)

format:
	./scripts/format.sh format

# Every appearance of Shared/AppIcon.icon: default, dark, clear, and tinted.
icon-preview:
	./scripts/icon-preview.sh
