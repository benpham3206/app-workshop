#if SENSORS
import Foundation
import os

@testable import {{TEST_HOST_NAME}}

/// A sensor with no hardware. A test sends the readings, answers the permission, and counts what the reader did.
///
/// `liveStreams` is the number of streams that were opened and have not ended. A sensor that is stopped has none, so
/// a test reads it to tell a stopped sensor from one that is still running.
final class FakeSensorSource: SensorSource {
    /// What the system says before the person has answered.
    var accessNow: SensorAccess
    /// What the system says after the permission prompt.
    var afterAsking: SensorAccess
    /// How many times the permission prompt was shown.
    private(set) var asked = 0
    /// How many times a stream was opened, which is how many times the hardware was started.
    private(set) var started = 0
    private var continuations: [AsyncStream<SensorEvent<Int>>.Continuation] = []
    private let running = OSAllocatedUnfairLock(initialState: 0)

    init(access: SensorAccess = .allowed, afterAsking: SensorAccess = .allowed) {
        accessNow = access
        self.afterAsking = afterAsking
    }

    var liveStreams: Int { running.withLock { $0 } }

    func access() -> SensorAccess { accessNow }

    func requestAccess() async -> SensorAccess {
        asked += 1
        accessNow = afterAsking
        return afterAsking
    }

    func events() -> AsyncStream<SensorEvent<Int>> {
        started += 1
        let running = running
        return AsyncStream { continuation in
            running.withLock { $0 += 1 }
            continuation.onTermination = { _ in running.withLock { $0 -= 1 } }
            continuations.append(continuation)
        }
    }

    func describe(_ value: Int, in locale: Locale) -> SensorText {
        SensorText(words: "Level \(value)", numbers: value.formatted(.number.locale(locale)))
    }

    /// Hands the reader a reading, as the hardware would.
    func send(_ value: Int, at moment: Date = .now) {
        for continuation in continuations { continuation.yield(.reading(Reading(value, at: moment))) }
    }

    /// Tells the reader the permission changed while it ran.
    func send(access: SensorAccess) {
        for continuation in continuations { continuation.yield(.access(access)) }
    }

    /// Ends the stream the way a source does when its hardware goes away.
    func finish() {
        for continuation in continuations { continuation.finish() }
    }
}

extension SensorReader {
    /// The words of the reading on screen, or nil when the row shows something else.
    var words: String? {
        if case .reading(let text) = state { text.words } else { nil }
    }
}

/// Lets the main actor run until `condition` holds, for at most a second. Returns whether it held.
func settle(until condition: () -> Bool) async -> Bool {
    for _ in 0..<1000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return condition()
}

/// Lets everything that is ready run, for a test that asserts nothing happened.
func drain() async {
    for _ in 0..<50 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(5))
}
#endif
