PYTHON ?= python3

DIRECTION ?=
ICON ?=
override export DIRECTION := $(value DIRECTION)
override export ICON := $(value ICON)
# JSON=1 makes `check` and `release-check` print one JSON document on standard output and nothing else there.
JSON ?=
JSON_QUIET := $(if $(filter 1,$(JSON)),@)
JSON_FLAG := $(if $(filter 1,$(JSON)), --json)
ifeq ($(JSON),1)
MAKEFLAGS += --no-print-directory
endif

.PHONY: check structure-check release-check icon-plan design-brief design design-choose icon-choose

# `check` has no commands of its own, so a starter adds to it either way: a prerequisite, as in
# `check: lint`, or commands. The structure check is read first, so it runs first.
check: structure-check

structure-check:
	$(JSON_QUIET)$(PYTHON) tools/readiness.py$(JSON_FLAG)

# Everything in the files that stops an App Store upload. It fails on a new app, and that is the point.
release-check:
	$(JSON_QUIET)$(PYTHON) tools/readiness.py --release$(JSON_FLAG)

icon-plan:
	$(PYTHON) tools/icon_plan.py --brief design/icon-brief.json --output docs/design/ICON-PLAN.md

# Choosing how the product looks, from the philosophy in product.json. docs/design/DESIGN-STEP.md walks through it.
# What to hand a model that will write design/directions.json.
design-brief:
	$(PYTHON) tools/design.py brief

# Checks the directions and writes docs/design/board/index.html: each one on the app's first screen.
design:
	$(PYTHON) tools/design.py board

design-choose:
	$(PYTHON) tools/design.py choose "$${DIRECTION}"

# Makes design/icons/<ICON> the app's icon.
icon-choose:
	$(PYTHON) tools/design.py icon "$${ICON}"

-include starter.mk
