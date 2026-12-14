import Foundation

/// Client REST des Cloud Functions AppPub.
///
/// Volontairement minimal : `URLSession`, pas de dépendance externe, pas de SDK
/// Parse. Le SDK n'appelle que trois fonctions, toutes en POST JSON.
final class ParseClient: @unchecked Sendable {

    private let appId: String
    private let restApiKey: String
    private let baseURL: URL
    private let session: URLSession
    private let debug: Bool

    init(
        appId: String,
        restApiKey: String,
        serverURL: URL,
        timeout: TimeInterval,
        debug: Bool,
        session: URLSession? = nil
    ) {
        self.appId = appId
        self.restApiKey = restApiKey
        self.baseURL = serverURL
        self.debug = debug

        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = timeout
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    // MARK: - Appels

    /// Exécute l'appel HTTP et renvoie le corps brut de la réponse.
    ///
    /// Sépare le transport du décodage : la télémétrie n'a rien à décoder, et ne
    /// doit pas échouer parce que le serveur a enrichi la forme de sa réponse.
    @discardableResult
    func callRaw(_ function: String, params: [String: Any?]) async throws -> Data {
        let url = baseURL
            .appendingPathComponent("functions")
            .appendingPathComponent(function)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(appId, forHTTPHeaderField: "X-Parse-Application-Id")
        request.setValue(restApiKey, forHTTPHeaderField: "X-Parse-REST-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Parse rejette les valeurs nulles implicites : on retire les clés vides.
        let body = params.compactMapValues { $0 }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        if debug { log("→ \(function) \(body)") }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AppPubError.network(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard (200..<300).contains(status) else {
            let payload = Self.jsonObject(from: data)
            let message = payload?["error"] as? String ?? "erreur HTTP \(status)"
            let code = payload?["code"] as? Int ?? status
            throw AppPubError.server(code: code, message: message)
        }

        if debug { log("← \(function) \(String(data: data, encoding: .utf8) ?? "")") }

        return data
    }

    /// Appelle une Cloud Function et décode le contenu de `result`.
    func call<T: Decodable>(_ function: String, params: [String: Any?]) async throws -> T {
        let data = try await callRaw(function, params: params)
        do {
            return try JSONDecoder().decode(ParseEnvelope<T>.self, from: data).result
        } catch {
            throw AppPubError.decoding(String(describing: error))
        }
    }

    /// Variante sans décodage, pour la télémétrie. Seul le code HTTP compte.
    func callIgnoringResult(_ function: String, params: [String: Any?]) async throws {
        _ = try await callRaw(function, params: params)
    }

    // MARK: - Divers

    private func log(_ message: String) {
        print("[AppPub] \(message)")
    }

    private static func jsonObject(from data: Data) -> [String: Any]? {
        guard let decoded = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return decoded as? [String: Any]
    }
}

/// Parse encapsule toujours la valeur de retour dans `{"result": …}`.
struct ParseEnvelope<T: Decodable>: Decodable {
    let result: T
}
