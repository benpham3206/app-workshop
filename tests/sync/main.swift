import Foundation

// The runner for the sync core: `checks`, `units`, `cases`, `actual`, `random`, and `measure`. `tests/generation/test_sync_core.py` compiles and runs it.
//
//   sync-runner cases CASES.json WORK_DIR [CASE_ID]
//   sync-runner random WORK_DIR FIRST_SEED COUNT
//   sync-runner checks

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let arguments = CommandLine.arguments.dropFirst()
switch arguments.first {
case "checks":
    for name in Checks.sync + Checks.accounts { print(name) }
case "units":
    guard arguments.count == 2 else { fail("usage: units WORK_DIR") }
    let work = URL(fileURLWithPath: Array(arguments)[1], isDirectory: true)
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    var failed = 0
    for result in UnitChecks.all(root: work) + FileChecks.all(root: work) + MoveChecks.all(root: work) + RefusalChecks.all(root: work) {
        if let problem = result.problem {
            failed += 1
            print("FAIL \(result.name): \(problem)")
        } else {
            print("ok \(result.name)")
        }
    }
    exit(failed == 0 ? 0 : 1)
case "cases":
    guard arguments.count >= 3 else { fail("usage: cases CASES.json WORK_DIR [CASE_ID]") }
    let list = Array(arguments)
    let file = try Cases.load(URL(fileURLWithPath: list[1]))
    let work = URL(fileURLWithPath: list[2], isDirectory: true)
    var failed = 0
    for item in file.cases where list.count < 4 || list[3] == item.id {
        if let problem = Cases.run(item, root: work) {
            failed += 1
            print("FAIL \(item.id): \(problem)")
        } else {
            print("ok \(item.id)")
        }
    }
    print("\(file.cases.count) cases, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
case "actual":
    // Prints the state a case ends in, for whoever writes the case's `expect`. A case passes only against a state a person read.
    guard arguments.count == 4 else { fail("usage: actual CASES.json WORK_DIR CASE_ID") }
    let list = Array(arguments)
    let file = try Cases.load(URL(fileURLWithPath: list[1]))
    guard let item = file.cases.first(where: { $0.id == list[3] }) else { fail("No case \(list[3]).") }
    let setups = item.devices.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    let world = try World(root: URL(fileURLWithPath: list[2], isDirectory: true).appending(path: item.id, directoryHint: .isDirectory), devices: setups, seeds: item.seeds, lenient: false)
    for step in item.steps { try world.run(step) }
    if let error = world.stepErrors.first { print("STEP ERROR: \(error)") }
    for violation in item.model == "SyncAccounts" ? world.accountViolations() : world.syncViolations() { print("VIOLATION: \(violation)") }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    print(String(decoding: try encoder.encode(world.snapshot()), as: UTF8.self))
case "random":
    guard arguments.count == 4, let first = Int(Array(arguments)[2]), let count = Int(Array(arguments)[3]) else { fail("usage: random WORK_DIR FIRST_SEED COUNT") }
    let work = URL(fileURLWithPath: Array(arguments)[1], isDirectory: true)
    var failures = 0, steps = 0
    for seed in first..<(first + count) {
        for history in [RandomRun.syncHistory(seed: seed), RandomRun.accountsHistory(seed: seed)] {
            steps += history.steps.count
            let folder = work.appending(path: "\(history.model)-\(seed)", directoryHint: .isDirectory)
            if let failure = RandomRun.execute(history, root: folder) {
                failures += 1
                let short = RandomRun.shorten(history, check: failure.violation.check, root: work.appending(path: "short-\(seed)", directoryHint: .isDirectory))
                print("FAIL seed \(seed) \(history.model): \(failure.violation) at step \(failure.step) of \(history.steps.count)")
                print("  shortened to \(short.steps.count) steps, devices \(short.devices.keys.sorted().joined(separator: ",")):")
                for step in short.steps { print("  \(RandomRun.describe(step))") }
                if failures >= 3 { print("Stopped after 3 failures."); exit(1) }
            }
        }
    }
    print("random: \(count) seeds from \(first), \(count * 2) histories, \(steps) steps, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
case "measure":
    // measure WORK_DIR [COUNT ...]: the file's size and the time of one whole-file save and one load, by history size.
    guard arguments.count >= 2 else { fail("usage: measure WORK_DIR [COUNT ...]") }
    let list = Array(arguments)
    let counts = list.dropFirst(2).compactMap(Int.init)
    for row in try Measure.run(counts: counts.isEmpty ? [100, 1_000, 10_000, 50_000] : counts, root: URL(fileURLWithPath: list[1], isDirectory: true)) {
        print("measure: \(row.revisions) revisions, \(row.bytes) bytes, save \(String(format: "%.1f", row.encodeAndWrite * 1000)) ms, load \(String(format: "%.1f", row.load * 1000)) ms")
    }
default:
    fail("usage: checks | units | cases | actual | random | measure")
}
