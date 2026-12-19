import Foundation

/// Routes only the mock endpoint through the in-process service.
final class MockVisitURLProtocol: URLProtocol, @unchecked Sendable {
    static let endpoint = URL(string: "https://field-visit.mock/visits")!

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockVisitURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private let lock = NSRecursiveLock()
    private var loadingTask: Task<Void, Never>?
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool {
        request.url == endpoint
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        lock.lock()
        stopped = false
        let request = self.request
        loadingTask = Task { @Sendable [self] in
            do {
                let (status, data) = try await MockVisitAPIService.shared.handle(request)
                try Task.checkCancellation()
                deliver(status: status, data: data, url: request.url)
            } catch {
                if !Task.isCancelled { deliver(error: error) }
            }
        }
        lock.unlock()
    }

    // Serialize delivery with stopLoading so a cancelled request cannot receive late callbacks.
    private func deliver(status: Int, data: Data, url: URL?) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        guard let url, let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        guard !stopped else { return }
        client?.urlProtocol(self, didLoad: data)
        guard !stopped else { return }
        client?.urlProtocolDidFinishLoading(self)
    }

    private func deliver(error: Error) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        client?.urlProtocol(self, didFailWithError: error)
    }

    override func stopLoading() {
        lock.lock()
        stopped = true
        loadingTask?.cancel()
        loadingTask = nil
        lock.unlock()
    }
}
