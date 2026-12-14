import Foundation

/// Intercepte les requêtes du SDK et répond selon des règles déclarées.
///
/// Permet de tester le cœur sans réseau, et d'inspecter exactement ce que le
/// SDK a envoyé — c'est ce qui compte le plus dans un SDK publicitaire.
final class MockURLProtocol: URLProtocol {

    private struct Stub {
        let body: String
        let status: Int
    }

    private static let lock = NSLock()
    private static var stubs: [String: Stub] = [:]
    private static var networkFailures: Set<String> = []
    private static var recorded: [(function: String, params: [String: Any])] = []

    // MARK: Pilotage depuis les tests

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        stubs = [:]
        networkFailures = []
        recorded = []
    }

    static func stub(function: String, body: String, status: Int = 200) {
        lock.lock()
        defer { lock.unlock() }
        stubs[function] = Stub(body: body, status: status)
    }

    static func failNetwork(for function: String) {
        lock.lock()
        defer { lock.unlock() }
        networkFailures.insert(function)
    }

    static func callCount(for function: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return recorded.filter { $0.function == function }.count
    }

    static func lastParams(for function: String) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return recorded.last { $0.function == function }?.params
    }

    // MARK: URLProtocol

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let function = request.url?.lastPathComponent ?? ""

        // `httpBody` est vidé par URLSession : on relit le flux.
        let bodyData = request.httpBody ?? Self.readStream(request.httpBodyStream)
        let decoded = try? JSONSerialization.jsonObject(with: bodyData)
        let params = (decoded as? [String: Any]) ?? [:]

        Self.lock.lock()
        Self.recorded.append((function: function, params: params))
        let shouldFail = Self.networkFailures.contains(function)
        let stub = Self.stubs[function]
        Self.lock.unlock()

        if shouldFail {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }

        let resolved = stub ?? Stub(body: #"{"result":{"fill":false}}"#, status: 200)

        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: resolved.status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(resolved.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readStream(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }

        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
