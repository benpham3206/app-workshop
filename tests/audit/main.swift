// Runs the audit's measurement tests on a Mac through Mac Catalyst, with no simulator. It prints one line for each test,
// "ok" or "FAIL" and its name. The arguments are the tests to leave out.
import XCTest

let left = Set(CommandLine.arguments.dropFirst())
var failed = 0
for test in AuditMeasurementTests.defaultTestSuite.tests {
    guard let name = test.name.split(separator: " ").last?.dropLast(), !left.contains(String(name)) else { continue }
    test.run()
    let passed = test.testRun.map { $0.hasSucceeded && !$0.hasBeenSkipped } ?? false
    if !passed { failed += 1 }
    print(passed ? "ok" : "FAIL", name)
}
exit(failed == 0 ? 0 : 1)
