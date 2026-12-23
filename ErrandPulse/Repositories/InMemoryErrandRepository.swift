import Foundation

/// In-memory repository used by unit tests and SwiftUI previews.
final class InMemoryErrandRepository: ErrandRepository {
    private(set) var household: Household?
    private(set) var errands: [Errand]
    private let now: () -> Date

    init(
        household: Household? = nil,
        errands: [Errand] = [],
        now: @escaping () -> Date = Date.init
    ) {
        self.household = household
        self.errands = errands
        self.now = now
    }

    func fetchHousehold() async throws -> Household? {
        household
    }

    func createHousehold(name: String, ownerDisplayName: String) async throws -> Household {
        guard household == nil else {
            throw ErrandRepositoryError.householdAlreadyExists
        }
        let date = now()
        let newHousehold = Household(
            name: name,
            ownerDisplayName: ownerDisplayName,
            createdAt: date,
            updatedAt: date
        )
        try newHousehold.validate()
        household = newHousehold
        return newHousehold
    }

    func updateHousehold(_ household: Household) async throws -> Household {
        guard let existing = self.household, existing.id == household.id else {
            throw ErrandRepositoryError.householdNotFound
        }
        var updated = household
        updated.scope = existing.scope
        updated.updatedAt = now()
        try updated.validate()
        self.household = updated
        return updated
    }

    func fetchErrands() async throws -> [Errand] {
        errands
    }

    func fetchErrand(id: String) async throws -> Errand? {
        errands.first { $0.id == id }
    }

    func createErrand(_ errand: Errand) async throws -> Errand {
        guard let household = self.household else {
            throw ErrandRepositoryError.householdNotFound
        }
        guard errand.householdID == household.id else {
            throw ErrandRepositoryError.householdMismatch
        }
        guard !errands.contains(where: { $0.id == errand.id }) else {
            throw ErrandRepositoryError.errandAlreadyExists(errand.id)
        }
        try ErrandRules.validate(errand, for: household)
        errands.append(errand)
        return errand
    }

    func updateErrand(_ errand: Errand) async throws -> Errand {
        guard let household = self.household else {
            throw ErrandRepositoryError.householdNotFound
        }
        guard let index = errands.firstIndex(where: { $0.id == errand.id }) else {
            throw ErrandRepositoryError.errandNotFound(errand.id)
        }
        let existing = errands[index]
        var updated = errand
        updated.updatedAt = now()
        try ErrandRules.validateUpdate(updated, existing: existing, for: household)
        errands[index] = updated
        return updated
    }

    func deleteErrand(id: String) async throws {
        guard let index = errands.firstIndex(where: { $0.id == id }) else {
            throw ErrandRepositoryError.errandNotFound(id)
        }
        errands.remove(at: index)
    }

    func updateErrandStatus(
        id: String,
        to status: ErrandStatus,
        assigneeID: String?
    ) async throws -> Errand {
        guard let household = self.household else {
            throw ErrandRepositoryError.householdNotFound
        }
        guard let index = errands.firstIndex(where: { $0.id == id }) else {
            throw ErrandRepositoryError.errandNotFound(id)
        }
        let updated = try ErrandRules.applyingStatus(
            status,
            to: errands[index],
            assigneeID: assigneeID,
            in: household,
            now: now()
        )
        errands[index] = updated
        return updated
    }
}
