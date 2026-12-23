import Foundation

enum ErrandValidationError: Error, LocalizedError, Equatable {
    case emptyTitle
    case missingHouseholdID
    case invalidDueDateRange
    case assigneeRequired
    case invalidAssignee
    case assigneeMismatch(expected: String, actual: String)
    case invalidTransition(from: ErrandStatus, to: ErrandStatus)

    var errorDescription: String? {
        switch self {
        case .emptyTitle:
            return "The errand needs a title."
        case .missingHouseholdID:
            return "The errand needs a household."
        case .invalidDueDateRange:
            return "The due end must be on or after the due start."
        case .assigneeRequired:
            return "This errand needs an assignee."
        case .invalidAssignee:
            return "The assignee is not valid."
        case let .assigneeMismatch(expected, actual):
            return "Member \(actual) cannot update an errand assigned to \(expected)."
        case let .invalidTransition(from, to):
            return "Cannot change status from \(from.displayName) to \(to.displayName)."
        }
    }
}
