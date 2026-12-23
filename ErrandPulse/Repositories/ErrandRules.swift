import Foundation

/// Shared write rules used by every `ErrandRepository` implementation.
enum ErrandRules {
    static func validate(_ errand: Errand, for household: Household) throws {
        try errand.validate()
        guard errand.householdID == household.id else {
            throw ErrandRepositoryError.householdMismatch
        }
        if let assigneeID = errand.assigneeID {
            guard household.members.contains(where: { $0.id == assigneeID }) else {
                throw ErrandRepositoryError.assigneeNotMember(assigneeID)
            }
        }
    }

    static func validateUpdate(_ updated: Errand, existing: Errand, for household: Household) throws {
        guard updated.id == existing.id else {
            throw ErrandRepositoryError.errandNotFound(updated.id)
        }
        guard updated.householdID == existing.householdID else {
            throw ErrandRepositoryError.householdMismatch
        }
        guard updated.status == existing.status else {
            throw ErrandRepositoryError.statusChangeNotAllowed
        }
        try validate(updated, for: household)
    }

    static func applyingStatus(
        _ status: ErrandStatus,
        to errand: Errand,
        assigneeID: String?,
        in household: Household,
        now: Date
    ) throws -> Errand {
        let updated = try errand.transitioning(to: status, assigneeID: assigneeID, now: now)
        try validate(updated, for: household)
        return updated
    }
}
