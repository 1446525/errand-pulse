import Foundation

protocol ErrandRepository {
    func fetchHousehold() async throws -> Household?
    func createHousehold(name: String, ownerDisplayName: String) async throws -> Household
    func updateHousehold(_ household: Household) async throws -> Household

    func fetchErrands() async throws -> [Errand]
    func fetchErrand(id: String) async throws -> Errand?
    func createErrand(_ errand: Errand) async throws -> Errand
    func updateErrand(_ errand: Errand) async throws -> Errand
    func deleteErrand(id: String) async throws
    func updateErrandStatus(
        id: String,
        to status: ErrandStatus,
        assigneeID: String?
    ) async throws -> Errand
}

extension ErrandRepository {
    func updateErrandStatus(id: String, to status: ErrandStatus) async throws -> Errand {
        try await updateErrandStatus(id: id, to: status, assigneeID: nil)
    }

    func fetchActivityState(now: Date = Date()) async throws -> ActivityState {
        ActivityState(errands: try await fetchErrands(), now: now)
    }
}

enum ErrandRepositoryError: Error, LocalizedError, Equatable {
    case householdNotFound
    case householdAlreadyExists
    case householdMismatch
    case errandNotFound(String)
    case errandAlreadyExists(String)
    case assigneeNotMember(String)
    case statusChangeNotAllowed

    var errorDescription: String? {
        switch self {
        case .householdNotFound:
            return "No household was found."
        case .householdAlreadyExists:
            return "A household already exists."
        case .householdMismatch:
            return "The errand belongs to a different household."
        case let .errandNotFound(id):
            return "Errand \(id) was not found."
        case let .errandAlreadyExists(id):
            return "Errand \(id) already exists."
        case let .assigneeNotMember(id):
            return "Member \(id) is not part of this household."
        case .statusChangeNotAllowed:
            return "Use the status update method to change an errand status."
        }
    }
}
