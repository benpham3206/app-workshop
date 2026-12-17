# Quality matrix

Select the rows that apply to the actual app. Record device, OS, build, result, and evidence. Simulator coverage alone does not prove hardware behavior. Use `GLASS-AND-PERFORMANCE.md` for runtime gates and `../design/NATIVE-REVIEW.md` for the full experience review.

## Representative devices

Record the oldest supported class, a common current class, and any materially different display or input class for **each selected platform**. Add the actual model and OS before beta. If a physical class is unavailable, keep its evidence pending and do not claim it was tested.

| Platform | Device and OS | Why this class matters | Build | Evidence status |
| --- | --- | --- | --- | --- |
| Primary | Pending | Oldest supported / baseline | | Pending |
| Primary | Pending | Common current | | Pending |
| Additional selected class | Pending | Different size, input, or performance | | Pending |

## Scenario checks

| Area | Scenario | Destination | Evidence | Result |
| --- | --- | --- | --- | --- |
| Core job | First useful result from a fresh install | Primary device | | Pending |
| Native experience | Complete job across sizes, appearances, states, and input methods | Each selected platform | | Pending |
{{IPHONE_TEST_MATRIX_ROW}}
| Recovery | Offline, interrupted, denied permission, or failed request | Primary device | | Pending |
| Data | Restart, migration, export/deletion, and sync conflict if used | Two devices if sync | | Pending |
| Accessibility | VoiceOver, large text, contrast, Reduce Motion | Each selected platform | | Pending |
| Localization | Long strings, plurals, right-to-left if supported | Each selected platform | | Pending |
| Glass | Navigation/control hierarchy, legibility over changing content, OS fallback | Each selected platform and appearance | | Pending |
| Glass accessibility | Increased contrast, reduced transparency, Reduce Motion, keyboard/focus | Representative devices | | Pending |
| Performance | Launch to first frame, and Start to first result: `make perf` | Representative physical devices; a simulator compares commits only | `docs/quality/evidence/perf-*.json` | Pending |
| Performance | Scroll hitches and CPU use, five flings down 2,000 entries: `make perf` | Representative physical devices; a simulator reports no hitch count | `docs/quality/evidence/perf-*.json` | Pending |
| Performance | Memory by the end of that scroll: `make perf` | Representative physical devices | `docs/quality/evidence/perf-*.json` | Pending |
| Performance | Cold launch after a restart, main-action response, long session, energy and thermal impact | Representative physical devices, by hand in Instruments | | Pending |
| Performance | Background and extension budgets if selected | Supported hardware | | Pending |
| Commerce | Purchase, restore, expiration, cancellation, refund if used | Sandbox/TestFlight | | Pending |
| System surfaces | Widget/activity/intent and extension failure if used | Supported hardware | | Pending |
| Distribution | Signed build, TestFlight install, reviewer path | Release candidate | | Pending |

Add focused automated tests for critical rules and regressions. Use previews and fixtures for visual states. Reserve manual device testing for platform behavior automation cannot establish.

For a performance comparison, record the same scenario and dataset before and after the change. Use Xcode and Instruments when a result regresses; report observed numbers rather than an unsupported universal target.

## What `make perf` fills

An app made with the `apple` starter has `make perf DEVICE=iphone|ipad|mac|watch`. Its records are the evidence for the three performance rows above. It runs the tests in `AppUITests/PerformanceTests.swift` on the Measure build, writes a record to `docs/quality/evidence/`, and compares it with the last record from the same device, OS, tests, and data. A change counts only past three standard errors of the difference between the two means, and never under 20 percent of the last mean. `STRICT=1` fails on a change for the worse past that margin. `RUNS=<n>` sets the measured runs per test.

A record from a simulator says in its first line that it compares commits on one Mac and sets no budget. Only a record from a device can set one. Set `DEVICE_ID` to a connected iPhone, iPad, or Apple Watch for that run; the build is then signed with your team. A measure that did not run is printed as not run, with the reason.

A Mac run needs automation mode, because the tests drive the screen. `automationmodetool` prints whether it is on. When macOS asks for your password, answer the prompt or cancel it. When the run cannot turn automation mode on, each measure prints as not run with Xcode's message. Close the prompt if it is still open: while it is, later test runs on that Mac can stall.

On a simulator, judge slower rows by the CPU instructions retired during the scroll. The scroll's durations do not move, because a fling takes the same time however long a row takes to draw.

These still need a person with the device:

- Cold launch. Each launch in `make perf` ends the last run first, which Apple's [launch time page](https://developer.apple.com/documentation/xcode/reducing-your-app-s-launch-time) (read 2026-12-14) calls a warm launch. Time a launch just after a restart.
- Scroll hitches, and the end of a long list. A simulator reports no hitch count, and the scroll stops after five flings.
- Every number for a budget: the oldest and a current device for each platform, and the baseline written in the Device and OS column.
- The response to your product's main action, a long session, energy and thermal impact, and extension budgets, measured in Instruments.
