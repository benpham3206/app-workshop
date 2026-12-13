import Foundation
import os

/// One owner for the first task's state. A view sends a named action; this owner runs an
/// injected operation (storage, sensor, network) and keeps the results.
///
/// State lives here, outside the views, so it survives a layout change: a rotation, a resized
/// window, or iPhone Duo opening and closing. Replace `operation` with your product's first
/// useful result.
@Observable
final class FirstTask {
    enum Phase: Equatable {
        case idle, working, failed(String)
    }

    private(set) var phase: Phase = .idle
    /// Newest first. Kept in memory; choose storage before a release.
    private(set) var entries: [Entry] = []

    private var work: Task<Void, Never>?
    private let operation: @Sendable () async throws -> String
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "first-task")

    init(operation: @escaping @Sendable () async throws -> String = { "It works." }) {
        self.operation = operation
    }

    /// A repeated tap while the task runs returns the running work instead of starting a second copy.
    @discardableResult
    func start() -> Task<Void, Never> {
        if let work { return work }
        phase = .working
        log.info("first task started")
        let work = Task {
            defer { self.work = nil }
            do {
                entries.insert(Entry(title: try await operation()), at: 0)
                phase = .idle
            } catch is CancellationError {
                phase = .idle
            } catch {
                // Interpolated strings are redacted unless marked public; keep user data private.
                log.error("first task failed: \(error.localizedDescription, privacy: .private)")
                phase = .failed(error.localizedDescription)
            }
        }
        self.work = work
        return work
    }

    /// Stops the running work. The task returns to idle and adds no result.
    func cancel() {
        work?.cancel()
    }

    /// Call when the person closes the failure message without trying again.
    func dismissFailure() {
        if case .failed = phase { phase = .idle }
    }

    func entry(_ id: Entry.ID?) -> Entry? {
        entries.first { $0.id == id }
    }

    /// Removes an entry. With an undo manager, Undo puts it back where it was and Redo removes it again.
    func remove(_ entry: Entry, undo: UndoManager? = nil) {
        guard let index = entries.firstIndex(of: entry) else { return }
        entries.remove(at: index)
        undo?.registerUndo(withTarget: self) { task in
            task.insert(entry, at: index, undo: undo)
        }
    }

    private func insert(_ entry: Entry, at index: Int, undo: UndoManager?) {
        entries.insert(entry, at: min(index, entries.count))
        undo?.registerUndo(withTarget: self) { task in
            task.remove(entry, undo: undo)
        }
    }
}
