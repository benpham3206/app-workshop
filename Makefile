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
# The reviewer command for make review. It can hold quotes and a semicolon, so it goes to the tool as typed. Make reads a dollar
# sign on the command line, so write it $$ there, or set REVIEWER in the environment, where it passes as typed.
override export REVIEWER := $(value REVIEWER)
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

.PHONY: check coverage-refresh coverage-xcode

.PHONY: validate plan init contracts example-plan generate adopt update features troubleshoot icon-plan process-guide design-guide sketch-read apple-deprecations hig-coverage hig-coverage-check verify check-python verify-xcode specs evidence record merge-ready histories review push-check hooks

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

# The starter's theme placement and the coverage inventory. `make verify` runs these first.
check:
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) tooling/theme_check.py
	@PYTHONDONTWRITEBYTECODE=1 $(PYTHON) tooling/coverage_check.py

coverage-refresh:
	@$(PYTHON) tooling/coverage_refresh.py

coverage-xcode:
	@$(PYTHON) tooling/coverage_check.py --xcode

# The tests, repository check, and linters. ALL=1 or AGAIN=1 adds Swift sync, the full update histories, and the type check.
# GitHub runs ALL=1. AGAIN=1 also rebuilds the Swift runner.
verify: check
	@$(PYTHON) tooling/run_tests.py $(if $(filter 1,$(ALL)),--all) $(if $(filter 0,$(LINT)),--no-lint)

# The type check and the lint alone. They need `python3 -m pip install --group check`, or the command they print.
check-python:
	$(PYTHON) tooling/check_python.py

# Builds generated apps and tests them with Xcode, side by side. A check whose inputs are the same as when it last passed
# prints NOT RUN AGAIN and the commit it passed at. AGAIN=1 runs every check, and PART=perf the checks of one CI job.
verify-xcode:
	@$(PYTHON) tooling/xcode_checks.py $(if $(PART),--part "$(PART)") $(if $(filter 1,$(AGAIN)),--again)

# Run the workflow's checks in a fresh clone of the commit and write a record under .ci-local/.
# XCODE=1 adds verify-xcode, and SPECS=1 adds specs. AGAIN=1 runs the unchanged Xcode checks too, as a release must.
# POST=1 leaves the record as a comment on the commit on GitHub. Only 1 turns an option on.
ci-local:
	$(PYTHON) tooling/ci_local.py $(if $(filter 1,$(XCODE)),--xcode) $(if $(filter 1,$(SPECS)),--specs) $(if $(filter 1,$(AGAIN)),--again) $(if $(filter 1,$(POST)),--post)

# Model-checks the protocols in core/specs with Java and tla2tools.jar. AGAIN=1 reruns unchanged inputs.
specs:
	$(PYTHON) core/specs/check.py

# Rewrite the check tables in RELEASE.md from the records in docs/release/records/.
evidence:
	$(PYTHON) tooling/evidence.py write

# Keep a record for a checkpoint. FILE is a .ci-local record or the output of `gh run view --json`.
record:
	$(PYTHON) tooling/evidence.py save "$(CHECKPOINT)" "$(FILE)"

# Say whether a pull request may merge: PR=47, or STATE=saved.json. PR needs `gh`.
merge-ready:
	$(PYTHON) tooling/merge_ready.py $(if $(STATE),--state "$(STATE)",$(PR)) $(addprefix --require ,$(REQUIRE))

# Runs update and adopt over SEEDS generated histories and checks each step. A failure prints the shortest history found. Takes minutes.
histories:
	$(PYTHON) tests/generation/update_histories.py --seeds "$(SEEDS)"

# A second model reads the commits that are not pushed yet, and its findings go to .reviews/<commit>.md.
# The reviewer is REVIEWER or `git config workshop.reviewer`. REVIEW_TIMEOUT is in seconds, 1200 by default.
# REVIEW_BASE names the one branch to compare with. Without it, the upstream, then origin/road-to-1.0, then the default branch.
review:
	@$(PYTHON) tooling/review.py run

# Fails unless HEAD has a passing review that covers every commit origin/road-to-1.0 lacks.
push-check:
	@$(PYTHON) tooling/review.py check

# Installs scripts/pre-push.sh as the clone's pre-push hook, which runs push-check on a push to road-to-1.0.
hooks:
	@$(PYTHON) tooling/review.py install-hook
