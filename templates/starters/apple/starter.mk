# Added by the starter. The planning targets live in Makefile.
# DEVICE is one of the devices this app was generated for: iphone, ipad, mac, or watch.
.PHONY: run test perf ci-test icon-preview format lint
DEVICE ?=
# For perf: RUNS is the measured runs per measure (XCTest's default is 5), and STRICT=1 fails on a
# change past the margin the two records' spread supports.
RUNS ?=
STRICT ?=

run:
	./scripts/run.sh run $(DEVICE)

test:
	./scripts/run.sh test $(DEVICE)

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
