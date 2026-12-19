import Foundation

/// In-process server used by the mock URLSession transport.
actor MockVisitAPIService {
    static let shared = MockVisitAPIService()

    enum Response: Sendable {
        case success
        case httpError(Int)
        case networkError(URLError.Code)
        case responseLost
    }

    struct Configuration: Sendable {
        var delay: Duration = .milliseconds(200)
        var responses: [Response] = []
    }

    private var configuration = Configuration()
    private var visits: [UUID: VisitAPIPayload] = [:]

    func configure(_ configuration: Configuration) {
        self.configuration = configuration
        visits.removeAll()
    }

    func storedVisitCount() -> Int { visits.count }

    func handle(_ request: URLRequest) async throws -> (Int, Data) {
        let delay = configuration.delay
        let response = configuration.responses.isEmpty ? .success : configuration.responses.removeFirst()
        try await Task.sleep(for: delay)

        switch response {
        case .httpError(let status):
            return (status, Data())
        case .networkError(let code):
            throw URLError(code)
        case .success, .responseLost:
            break
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard request.httpMethod == "POST",
              let body = bodyData(from: request),
              let payload = try? decoder.decode(VisitAPIPayload.self, from: body),
              request.value(forHTTPHeaderField: "Idempotency-Key") == payload.id.uuidString else {
            return (400, Data())
        }
        if let existing = visits[payload.id], existing != payload {
            return (409, Data())
        }
        let status = visits[payload.id] == nil ? 201 : 200
        visits[payload.id] = payload
        if case .responseLost = response {
            throw URLError(.networkConnectionLost)
        }
        return (status, try JSONEncoder().encode(VisitReceipt(id: payload.id)))
    }

    // URLSession may expose a POST body as a stream to URLProtocol.
    private func bodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count >= 0 else { return nil }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}
