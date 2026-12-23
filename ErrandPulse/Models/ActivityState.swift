import Foundation

/// Aggregate household state for the single Live Activity: the current errand and the next two.
struct ActivityState: Codable, Hashable, Sendable {
    var currentErrand: Errand?
    var nextErrands: [Errand]
    var updatedAt: Date

    var isEmpty: Bool {
        currentErrand == nil
    }

    init(currentErrand: Errand?, nextErrands: [Errand], updatedAt: Date) {
        self.currentErrand = currentErrand
        self.nextErrands = nextErrands
        self.updatedAt = updatedAt
    }

    init(errands: [Errand], now: Date = Date()) {
        let activeErrands = errands
            .filter { $0.status.isActive }
            .sorted(by: Self.ordersBefore)
        self.currentErrand = activeErrands.first
        self.nextErrands = Array(activeErrands.dropFirst().prefix(2))
        self.updatedAt = now
    }

    private static func ordersBefore(_ lhs: Errand, _ rhs: Errand) -> Bool {
        if lhs.status.activityPriority != rhs.status.activityPriority {
            return lhs.status.activityPriority < rhs.status.activityPriority
        }
        let lhsDueDate = lhs.dueStart ?? lhs.dueEnd
        let rhsDueDate = rhs.dueStart ?? rhs.dueEnd
        if let lhsDueDate, let rhsDueDate {
            if lhsDueDate != rhsDueDate {
                return lhsDueDate < rhsDueDate
            }
        } else if lhsDueDate != nil {
            return true
        } else if rhsDueDate != nil {
            return false
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt < rhs.createdAt
        }
        return lhs.id < rhs.id
    }
}
