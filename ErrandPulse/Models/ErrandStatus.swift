import Foundation

/// The lifecycle state of an errand.
enum ErrandStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case open
    case claimed
    case onMyWay
    case done
    case snoozed

    var displayName: String {
        switch self {
        case .open:
            return "Open"
        case .claimed:
            return "Claimed"
        case .onMyWay:
            return "On my way"
        case .done:
            return "Done"
        case .snoozed:
            return "Snoozed"
        }
    }

    /// Active errands can appear in the household Live Activity.
    var isActive: Bool {
        switch self {
        case .open, .claimed, .onMyWay:
            return true
        case .done, .snoozed:
            return false
        }
    }

    /// Lower values are shown first in the Live Activity and errand list.
    var activityPriority: Int {
        switch self {
        case .onMyWay:
            return 0
        case .claimed:
            return 1
        case .open:
            return 2
        case .snoozed:
            return 3
        case .done:
            return 4
        }
    }

    /// Allowed next states for the MVP state machine.
    var allowedTransitions: Set<ErrandStatus> {
        switch self {
        case .open:
            return [.claimed, .snoozed]
        case .claimed:
            return [.onMyWay, .open, .snoozed]
        case .onMyWay:
            return [.done, .snoozed]
        case .snoozed:
            return [.open, .claimed]
        case .done:
            return []
        }
    }

    func canTransition(to newStatus: ErrandStatus) -> Bool {
        allowedTransitions.contains(newStatus)
    }
}
