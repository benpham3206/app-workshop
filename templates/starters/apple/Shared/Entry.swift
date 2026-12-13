import Foundation

/// One saved result of the first task. Replace its fields with what your product makes.
struct Entry: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var title: String
    var created: Date

    init(id: UUID = UUID(), title: String, created: Date = .now) {
        self.id = id
        self.title = title
        self.created = created
    }
}
