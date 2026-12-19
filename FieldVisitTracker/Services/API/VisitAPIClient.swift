import Foundation

protocol VisitAPIProviding: Sendable {
    func submit(_ visit: VisitSnapshot) async throws -> VisitReceipt
}

struct VisitReceipt: Codable, Equatable, Sendable {
    let id: UUID
}

struct VisitAPIPayload: Codable, Equatable, Sendable {
    let id: UUID
    let shopName: String
    let outcome: VisitOutcome
    let notes: String
    let createdAt: Date

    init(visit: VisitSnapshot) {
        id = visit.id
        shopName = visit.shopName
        outcome = visit.outcome
        notes = visit.notes
        createdAt = visit.createdAt
    }
}

enum VisitAPIError: LocalizedError, Equatable, Sendable {
    case encoding
    case invalidResponse
    case invalidReceipt
    case httpStatus(Int)
    case network(URLError.Code)
    case transport(String)

    var isRetryable: Bool {
        switch self {
        case .httpStatus(let status):
            return status == 408 || status == 429 || (500...599).contains(status)
        case .network(let code):
            return [.notConnectedToInternet, .timedOut, .networkConnectionLost,
                    .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                    .internationalRoamingOff, .dataNotAllowed].contains(code)
        default:
            return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .encoding: return "The visit could not be encoded."
        case .invalidResponse: return "The server returned an invalid response."
        case .invalidReceipt: return "The server did not confirm the expected visit."
        case .httpStatus(let status): return "The server returned HTTP \(status)."
        case .network(let code): return "Network request failed. \(URLError(code).localizedDescription)"
        case .transport(let detail): return "The request failed. \(detail)"
        }
    }
}

struct VisitAPIClient: VisitAPIProviding {
    let endpoint: URL
    let session: URLSession

    func submit(_ visit: VisitSnapshot) async throws -> VisitReceipt {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(visit.id.uuidString, forHTTPHeaderField: "Idempotency-Key")
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            request.httpBody = try encoder.encode(VisitAPIPayload(visit: visit))
        } catch {
            throw VisitAPIError.encoding
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if let error = error as? URLError { throw VisitAPIError.network(error.code) }
            throw VisitAPIError.transport(error.localizedDescription)
        }
        guard let response = response as? HTTPURLResponse else {
            throw VisitAPIError.invalidResponse
        }
        guard (200...299).contains(response.statusCode) else {
            throw VisitAPIError.httpStatus(response.statusCode)
        }
        guard let receipt = try? JSONDecoder().decode(VisitReceipt.self, from: data),
              receipt.id == visit.id else {
            throw VisitAPIError.invalidReceipt
        }
        return receipt
    }
}
