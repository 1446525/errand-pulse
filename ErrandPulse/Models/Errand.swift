import Foundation

struct Errand: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var householdID: String
    var title: String
    var note: String
    var status: ErrandStatus
    var assigneeID: String?
    var dueStart: Date?
    var dueEnd: Date?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        householdID: String,
        title: String,
        note: String = "",
        status: ErrandStatus = .open,
        assigneeID: String? = nil,
        dueStart: Date? = nil,
        dueEnd: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.householdID = householdID
        self.title = title
        self.note = note
        self.status = status
        self.assigneeID = assigneeID
        self.dueStart = dueStart
        self.dueEnd = dueEnd
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    func validate() throws {
        if householdID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ErrandValidationError.missingHouseholdID
        }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ErrandValidationError.emptyTitle
        }
        if let dueStart, let dueEnd, dueEnd < dueStart {
            throw ErrandValidationError.invalidDueDateRange
        }
        if let assigneeID, assigneeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ErrandValidationError.invalidAssignee
        }
        switch status {
        case .claimed, .onMyWay, .done:
            if assigneeID == nil {
                throw ErrandValidationError.assigneeRequired
            }
        case .open, .snoozed:
            break
        }
    }

    /// Returns a copy with a new status after checking the transition and assignee rules.
    func transitioning(
        to newStatus: ErrandStatus,
        assigneeID: String? = nil,
        now: Date = Date()
    ) throws -> Errand {
        guard status.canTransition(to: newStatus) else {
            throw ErrandValidationError.invalidTransition(from: status, to: newStatus)
        }
        var updated = self
        switch newStatus {
        case .open:
            updated.assigneeID = nil
        case .claimed:
            guard let assigneeID,
                  !assigneeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ErrandValidationError.assigneeRequired
            }
            updated.assigneeID = assigneeID
        case .onMyWay, .done:
            guard let currentAssignee = updated.assigneeID,
                  !currentAssignee.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ErrandValidationError.assigneeRequired
            }
            if let assigneeID, assigneeID != currentAssignee {
                throw ErrandValidationError.assigneeMismatch(
                    expected: currentAssignee,
                    actual: assigneeID
                )
            }
        case .snoozed:
            if let assigneeID,
               let currentAssignee = updated.assigneeID,
               assigneeID != currentAssignee {
                throw ErrandValidationError.assigneeMismatch(
                    expected: currentAssignee,
                    actual: assigneeID
                )
            }
        }
        updated.status = newStatus
        updated.updatedAt = now
        return updated
    }
}
