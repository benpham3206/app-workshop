PYTHON ?= python3

.PHONY: check release-check icon-plan

check:
	$(PYTHON) tools/readiness.py

# Everything in the files that stops an App Store upload. It fails on a new app, and that is the point.
release-check:
	$(PYTHON) tools/readiness.py --release

icon-plan:
	$(PYTHON) tools/icon_plan.py --brief design/icon-brief.json --output docs/design/ICON-PLAN.md

-include starter.mk
