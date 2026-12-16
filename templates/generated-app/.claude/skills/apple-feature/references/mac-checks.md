# Mac checks

Use Python 3 and an Xcode toolchain with the target SDKs and `xcresulttool get test-results summary`. Use a scratch checkout if the project's build phases write to its source tree. Take turns with other users of Xcode.

Run one type-check per target and conditional configuration. Read the target's Swift files, module name, target triple, SDK, and compiler options from its build settings or recorded Swift invocation. Keep the real language mode, defines, dependency search paths, and macro flags. Make generated sources and dependent Swift modules available first. Exclude compiler output and link options. A short example for a standalone Swift target follows.

```sh
python3 "$skill_dir/scripts/apple-check.py" typecheck --sdk macosx --target arm64-apple-macos14.0 --module Example --swift-flag=-D --swift-flag=FEATURE_NOTES Sources/Notes.swift
```

A successful type-check can miss project wiring, resources, Objective-C targets, linker failures, and runtime behavior. For mixed-language or generated projects, use the project's own build for those checks. A simulator SDK and target triple can type-check without booting a simulator.

Select native Mac unit tests explicitly. Confirm the scheme and build phases run no UI action, the host honors `LSBackgroundOnly`, and tests never present permissions, StoreKit, or custom windows. Use fake services where these paths would open one. The Xcode flag applies to generated Info.plists. With a custom plist, make a background-only test host in the project before running. The setting removes normal host presentation and cannot prevent a test from opening a window.

```sh
python3 "$skill_dir/scripts/apple-check.py" test --project Example.xcodeproj --scheme Example --only ExampleTests --output "$TMPDIR/example-test-run"
```

Use `--workspace` for a workspace scheme. Give each run a fresh output directory and keep its report. The tool selects the native Mac destination, runs in one lane, and fails on a nonzero Xcode exit, invalid report, a failed test, or zero executed tests. The report prints skips separately. Compare the count with the expected selection if every requested test must run.

A draft pull request may have skipped CI jobs. Read the job and report before using it as evidence. A Mac unit test cannot confirm a sensor prompt, haptics, audio route changes, or a StoreKit sheet on an iPhone or iPad.
