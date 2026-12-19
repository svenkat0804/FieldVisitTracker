import SwiftUI

extension NetworkState {
    var title: String {
        switch self {
        case .unknown: return "Checking connection"
        case .offline: return "Offline"
        case .online: return "Online"
        }
    }

    var symbol: String {
        switch self {
        case .unknown: return "network"
        case .offline: return "wifi.slash"
        case .online: return "network"
        }
    }
}

extension VisitOutcome {
    var title: String {
        switch self {
        case .completed: return "Completed"
        case .followUpRequired: return "Follow-up required"
        case .shopClosed: return "Shop closed"
        case .unsuccessful: return "Unsuccessful"
        }
    }
}

extension SyncStatus {
    var title: String {
        switch self {
        case .pending: return "Pending"
        case .synced: return "Synced"
        case .failed: return "Failed"
        }
    }

    var symbol: String {
        switch self {
        case .pending: return "clock"
        case .synced: return "checkmark.circle"
        case .failed: return "exclamationmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .pending: return .orange
        case .synced: return .green
        case .failed: return .red
        }
    }
}
