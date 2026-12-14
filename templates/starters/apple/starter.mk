# Added by the starter. The planning targets live in Makefile.
# DEVICE is one of the devices this app was generated for: iphone, ipad, mac, or watch.
.PHONY: run test ci-test icon-preview format lint
DEVICE ?=

run:
	./scripts/run.sh run $(DEVICE)

test:
	./scripts/run.sh test $(DEVICE)

ci-test:
	./scripts/run.sh ci

# The Swift against .swift-format, which is yours to change. `make check` runs lint after the
# structure check. `make format` rewrites the files.
check::
	./scripts/format.sh lint

lint:
	./scripts/format.sh lint

format:
	./scripts/format.sh format

# Every appearance of Shared/AppIcon.icon: default, dark, clear, and tinted.
icon-preview:
	./scripts/icon-preview.sh
