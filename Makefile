PYTHON ?= python3
CONFIG ?= examples/neutral-preview/product.json
OUTPUT ?= dist/neutral-preview
STARTER ?=
PROJECT ?=
override export PROJECT := $(value PROJECT)
SKETCH ?=
override export SKETCH := $(value SKETCH)
# A reason can hold a quote, so WHY goes to the tool as it was typed. Make reads a dollar sign on the command line, so write it $$.
override export WHY := $(value WHY)
ON ?=
OFF ?=
CHOOSE ?=
CHECKS_ON ?=
CHECKS_OFF ?=
JSON ?=
APPLY ?=
PRESET ?= minimal
NAME ?=
SLUG ?=
ICON_BRIEF ?= dist/neutral-preview/design/icon-brief.json
ICON_OUTPUT ?= dist/neutral-preview/docs/design/ICON-PLAN.md
SEEDS ?= 500
PART ?=
AGAIN ?=

.PHONY: validate plan init contracts example-plan generate adopt update features troubleshoot icon-plan process-guide design-guide sketch-read apple-deprecations hig-coverage hig-coverage-check verify sync-faults check-python verify-builder-files verify-xcode specs mutants evidence record merge-ready histories

validate:
	$(PYTHON) tooling/scaffold.py validate --config "$(CONFIG)"

plan:
	$(PYTHON) tooling/scaffold.py plan --config "$(CONFIG)"

init:
	$(PYTHON) tooling/scaffold.py init --preset "$(PRESET)" --name "$(NAME)" --slug "$(SLUG)" --output "$(OUTPUT)"

contracts:
	$(PYTHON) tooling/scaffold.py contracts

example-plan:
	$(PYTHON) tooling/scaffold.py plan --config examples/every-field/product.json --output examples/every-field/plan.json

generate:
	$(PYTHON) tooling/scaffold.py generate --config "$(CONFIG)" --output "$(OUTPUT)" $(if $(STARTER),--starter "$(STARTER)")

adopt:
	$(PYTHON) tooling/scaffold.py adopt --config "$(CONFIG)" --project "$${PROJECT}"

update:
	$(PYTHON) tooling/scaffold.py update --project "$${PROJECT}" $(if $(APPLY),--apply)

# The workshop's features, sensors, and checks as a checklist: [x] on, [ ] off. PROJECT=dist/my-app or CONFIG=my-app.json
# shows one app, and each feature that is on says how many tests come with it. ON=, OFF=, CHOOSE=module=option,
# CHECKS_ON=, and CHECKS_OFF= with WHY="..." change product.json and print the report of `make update`. APPLY=1 applies it.
# JSON=1 prints data. Only 1 turns an option on. CONFIG counts only when it is named, because other targets default it.
FEATURE_ARGS = $(if $(PROJECT),--project "$${PROJECT}") $(if $(filter command line environment override,$(origin CONFIG)),--config "$(CONFIG)") $(if $(ON),--on "$(ON)") $(if $(OFF),--off "$(OFF)") $(if $(CHOOSE),--choose "$(CHOOSE)") $(if $(CHECKS_ON),--checks-on "$(CHECKS_ON)") $(if $(CHECKS_OFF),--checks-off "$(CHECKS_OFF)") $(if $(filter 1,$(APPLY)),--apply) $(if $(filter 1,$(JSON)),--json)

features:
	$(PYTHON) tooling/features.py $(FEATURE_ARGS)

troubleshoot:
	$(PYTHON) tooling/troubleshoot.py --config "$(CONFIG)"

icon-plan:
	$(PYTHON) tooling/icon_plan.py --brief "$(ICON_BRIEF)" --output "$(ICON_OUTPUT)"

process-guide:
	$(PYTHON) tooling/process_guide.py

design-guide:
	$(PYTHON) tooling/design_guide.py

# Reads the colors and type a builder drew in Sketch into PROJECT's product.json. Sketch need not be running.
sketch-read:
	$(PYTHON) tooling/sketch.py "$${SKETCH}" --project "$${PROJECT}"

# Reads the installed Xcode SDK for APIs Apple deprecated without a build warning. Run after each Xcode update.
apple-deprecations:
	$(PYTHON) tooling/apple_sdk.py
	$(PYTHON) tooling/design_guide.py

# Reads every Human Interface Guidelines page from developer.apple.com. The check names each page Apple changed.
hig-coverage:
	$(PYTHON) tooling/apple_hig.py
	$(PYTHON) tooling/design_guide.py

hig-coverage-check:
	$(PYTHON) tooling/apple_hig.py --check

# Break the subject of each document check in a throwaway copy, and require its test to fail.
mutants:
	$(PYTHON) tooling/mutants.py tests/generation/mutants.json

# Every test, the repository check, the mutants, and the Python checks. A test that reads a document owes a mutant.
# pyright and ruff at the versions in pyproject.toml run when they are installed, and print NOT RUN when not.
verify:
	$(PYTHON) tooling/run_tests.py tests/generation --mutants tests/generation/mutants.json --verify-repo --check-python
	@$(MAKE) --no-print-directory sync-faults

# Plant each fault in the Swift sync core and in the audit's measurements, and require its test to fail. The faults need
# a Swift compiler, so a machine without one prints NOT RUN, and the Ubuntu runner does.
sync-faults:
	@if xcrun --find swiftc >/dev/null 2>&1; then $(PYTHON) tooling/mutants.py tests/generation/mutants-swift.json --jobs 8; else echo "NOT RUN: the planted faults in the Swift code need a Swift compiler."; fi

# The type check and the lint alone. They need `python3 -m pip install --group check`, or the command they print.
check-python:
	$(PYTHON) tooling/check_python.py

verify-builder-files:
	$(PYTHON) -m unittest tests/generation/test_builder_files.py -v

# Builds generated apps and tests them with Xcode, side by side. A check whose inputs are the same as when it last passed
# prints NOT RUN AGAIN and the commit it passed at. AGAIN=1 runs every check, and PART=perf the checks of one CI job.
verify-xcode:
	@$(PYTHON) tooling/xcode_checks.py $(if $(PART),--part "$(PART)") $(if $(filter 1,$(AGAIN)),--again)

# Run the workflow's checks in a fresh clone of the commit and write a record under .ci-local/.
# XCODE=1 adds verify-xcode, and SPECS=1 adds specs. AGAIN=1 runs the unchanged Xcode checks too, as a release must.
# POST=1 leaves the record as a comment on the commit on GitHub. Only 1 turns an option on.
ci-local:
	$(PYTHON) tooling/ci_local.py $(if $(filter 1,$(XCODE)),--xcode) $(if $(filter 1,$(SPECS)),--specs) $(if $(filter 1,$(AGAIN)),--again) $(if $(filter 1,$(POST)),--post)

# Model-checks the protocols in core/specs. Needs Java and tla2tools.jar; see core/specs/README.md.
specs:
	./core/specs/check.sh

# Rewrite the check tables in RELEASE.md from the records in docs/release/records/.
evidence:
	$(PYTHON) tooling/evidence.py write

# Keep a record for a checkpoint. FILE is a .ci-local record or the output of `gh run view --json`.
record:
	$(PYTHON) tooling/evidence.py save "$(CHECKPOINT)" "$(FILE)"

# Say whether a pull request may merge: PR=47, or STATE=saved.json. PR needs `gh`.
merge-ready:
	$(PYTHON) tooling/merge_ready.py $(if $(STATE),--state "$(STATE)",$(PR)) $(addprefix --require ,$(REQUIRE))

# Runs update and adopt over SEEDS generated histories, then writes core/specs/traces/ again. Takes minutes.
histories:
	$(PYTHON) tests/generation/update_histories.py --seeds "$(SEEDS)"
