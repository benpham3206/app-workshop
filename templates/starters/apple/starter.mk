# Added by the starter. The planning targets live in Makefile.
# DEVICE is one of the devices this app was generated for: iphone, ipad, mac, or watch.
.PHONY: run test ci-test icon-preview
DEVICE ?=

run:
	./scripts/run.sh run $(DEVICE)

test:
	./scripts/run.sh test $(DEVICE)

ci-test:
	./scripts/run.sh ci

# Every appearance of Shared/AppIcon.icon: default, dark, clear, and tinted.
icon-preview:
	./scripts/icon-preview.sh
