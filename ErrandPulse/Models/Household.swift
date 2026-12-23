import Foundation

/// Which CloudKit database holds the household.
enum HouseholdScope: String, Codable, Hashable, Sendable {
    case privateDatabase
    case sharedDatabase
}

enum HouseholdValidationError: Error, LocalizedError, Equatable {
    case emptyName
    case emptyOwnerDisplayName
    case emptyMemberDisplayName
    case missingOwnerMember

    var errorDescription: String? {
        switch self {
        case .emptyName:
            return "The household needs a name."
        case .emptyOwnerDisplayName:
            return "The household needs an owner name."
        case .emptyMemberDisplayName:
            return "Every member needs a display name."
        case .missingOwnerMember:
            return "The household needs an owner member."
        }
    }
}

struct Household: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var ownerDisplayName: String
    var members: [Member]
    var scope: HouseholdScope
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        name: String,
        ownerDisplayName: String,
        members: [Member] = [],
        scope: HouseholdScope = .privateDatabase,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.ownerDisplayName = ownerDisplayName
        if members.isEmpty {
            self.members = [
                Member(displayName: ownerDisplayName, role: .owner, updatedAt: createdAt)
            ]
        } else {
            self.members = members
        }
        self.scope = scope
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    func validate() throws {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw HouseholdValidationError.emptyName
        }
        if ownerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw HouseholdValidationError.emptyOwnerDisplayName
        }
        guard members.contains(where: { $0.role == .owner }) else {
            throw HouseholdValidationError.missingOwnerMember
        }
        if members.contains(where: { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            throw HouseholdValidationError.emptyMemberDisplayName
        }
    }
}
