import Foundation

enum VisitOutcome: String, CaseIterable, Codable, Sendable {
    case completed
    case followUpRequired
    case shopClosed
    case unsuccessful
}
