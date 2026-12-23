import Foundation

enum MemberRole: String, Codable, CaseIterable, Hashable, Sendable {
    case owner
    case member
}

struct Member: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var displayName: String
    var role: MemberRole
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        displayName: String,
        role: MemberRole = .member,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.role = role
        self.updatedAt = updatedAt
    }
}
