import XCTest
@testable import AppPub

/// Tests du cœur du SDK, avec un `URLProtocol` simulé.
///
/// Aucun appel réseau réel : on vérifie ce qui porte la logique — les paramètres
/// envoyés, la gestion du no-fill, la déduplication et la file d'attente.
final class AppPubTests: XCTestCase {

    private var sdk: AppPub!
    private var storage: MemoryStorage!

    override func setUp() async throws {
        try await super.setUp()
        MockURLProtocol.reset()
        storage = MemoryStorage()
        sdk = AppPub()
    }

    override func tearDown() async throws {
        MockURLProtocol.reset()
        try await super.tearDown()
    }

    // MARK: Helpers

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    /// `batch: false` par défaut : les tests de télémétrie historiques vérifient
    /// l'envoi immédiat. Le regroupement a ses propres tests.
    private func configure(referralCode: String? = nil, storage: MemoryStorage? = nil, batch: Bool = false, flushDelay: TimeInterval = 90) async {
        let config = AppPubConfig(
            sdkKey: "ap_test",
            appId: "APPID",
            restApiKey: "RESTKEY",
            externalUserId: "user_1",
            referralCode: referralCode,
            appVersion: "2.1.0",
            country: "FR",
            language: "fr-FR"
        )
        await sdk.configure(config, storage: storage ?? self.storage, session: makeSession())
        await sdk.setBatchImpressions(batch, flushDelay: flushDelay)
    }

    private static let fillJSON = """
    {"result":{"fill":true,"token":"tok_1","campaignId":"c1","creativeId":"cr1",
    "placementId":"p1","format":"banner_320x50",
    "image":{"url":"https://cdn.example/x.png","width":320,"height":50},
    "width":320,"height":50,"altText":null,"headline":null,"body":null,"ctaLabel":null,
    "clickUrl":"https://boutique.fr/promo?ref=A3F9C2&ap_c=c1",
    "referralApplied":true,"referralSource":"sdk","refreshSeconds":60,
    "servedAt":"2026-07-25T12:00:00.000Z"}}
    """

    // MARK: Configuration

    /// Seule la clé SDK est obligatoire : le reste vient des valeurs publiques de la régie.
    func testConfigNeedsOnlySdkKey() {
        let config = AppPubConfig(sdkKey: "ap_test")
        XCTAssertEqual(config.appId, AppPubDefaults.appId)
        XCTAssertEqual(config.restApiKey, AppPubDefaults.restApiKey)
        XCTAssertEqual(config.serverURL.absoluteString, "https://api.apppub.fr")
        XCTAssertFalse(AppPubDefaults.appId.isEmpty)
        XCTAssertFalse(AppPubDefaults.restApiKey.isEmpty)
    }

    func testDeviceIdIsGeneratedAndPersisted() async {
        await configure()
        let first = await sdk.currentDeviceId
        XCTAssertNotNil(first)

        let other = AppPub()
        await other.configure(
            AppPubConfig(sdkKey: "ap_test", appId: "APPID", restApiKey: "RESTKEY"),
            storage: storage,
            session: makeSession()
        )
        let second = await other.currentDeviceId
        XCTAssertEqual(first, second, "le deviceId doit survivre à un redémarrage")
    }

    func testFetchWithoutConfigureThrows() async {
        do {
            _ = try await sdk.fetchBanner(placement: "game_end")
            XCTFail("un appel sans configure doit échouer")
        } catch let error as AppPubError {
            guard case .notConfigured = error else {
                return XCTFail("erreur inattendue : \(error)")
            }
        } catch {
            XCTFail("erreur inattendue : \(error)")
        }
    }

    // MARK: Parrainage

    func testReferralCodeFromConfigureIsKept() async {
        await configure(referralCode: "A3F9C2")
        let code = await sdk.currentReferralCode
        XCTAssertEqual(code, "A3F9C2")
    }

    func testSetReferralUpdatesCodeAtRuntime() async {
        await configure()
        var code = await sdk.currentReferralCode
        XCTAssertNil(code)

        await sdk.setReferral(code: "ZZZ999")
        code = await sdk.currentReferralCode
        XCTAssertEqual(code, "ZZZ999")
    }

    func testReferralCodeSurvivesRestart() async {
        await configure()
        await sdk.setReferral(code: "PERSIST1")

        let other = AppPub()
        await other.configure(
            AppPubConfig(sdkKey: "ap_test", appId: "APPID", restApiKey: "RESTKEY"),
            storage: storage,
            session: makeSession()
        )
        let code = await other.currentReferralCode
        XCTAssertEqual(code, "PERSIST1")
    }

    func testClearReferralWipesStorage() async {
        await configure(referralCode: "A3F9C2")
        await sdk.clearReferral()

        let other = AppPub()
        await other.configure(
            AppPubConfig(sdkKey: "ap_test", appId: "APPID", restApiKey: "RESTKEY"),
            storage: storage,
            session: makeSession()
        )
        let code = await other.currentReferralCode
        XCTAssertNil(code)
    }

    func testEmptyStringMeansNoCode() async {
        await configure()
        await sdk.setReferral(code: "")
        let code = await sdk.currentReferralCode
        XCTAssertNil(code)
    }

    func testReferralCodeIsSentToGetBanner() async throws {
        MockURLProtocol.stub(function: "getBanner", body: Self.fillJSON)
        await configure(referralCode: "A3F9C2")

        _ = try await sdk.fetchBanner(placement: "game_end")

        let params = MockURLProtocol.lastParams(for: "getBanner")
        XCTAssertEqual(params?["referralCode"] as? String, "A3F9C2")
    }

    func testCodeSetAfterConfigureIsSentOnNextCall() async throws {
        MockURLProtocol.stub(function: "getBanner", body: Self.fillJSON)
        await configure()

        _ = try await sdk.fetchBanner(placement: "game_end")
        XCTAssertNil(MockURLProtocol.lastParams(for: "getBanner")?["referralCode"])

        await sdk.setReferral(code: "LATE42")
        _ = try await sdk.fetchBanner(placement: "game_end")
        XCTAssertEqual(
            MockURLProtocol.lastParams(for: "getBanner")?["referralCode"] as? String,
            "LATE42"
        )
    }

    // MARK: Serving

    func testGetBannerSendsFullContext() async throws {
        MockURLProtocol.stub(function: "getBanner", body: Self.fillJSON)
        await configure()

        _ = try await sdk.fetchBanner(placement: "game_end", format: "banner_320x50")

        let params = try XCTUnwrap(MockURLProtocol.lastParams(for: "getBanner"))
        XCTAssertEqual(params["sdkKey"] as? String, "ap_test")
        XCTAssertEqual(params["placement"] as? String, "game_end")
        XCTAssertEqual(params["format"] as? String, "banner_320x50")
        XCTAssertEqual(params["platform"] as? String, "ios")
        XCTAssertEqual(params["appVersion"] as? String, "2.1.0")
        XCTAssertEqual(params["country"] as? String, "FR")
        XCTAssertEqual(params["sdkVersion"] as? String, AppPub.version)
        XCTAssertNotNil(params["deviceId"])
    }

    func testFillIsDecoded() async throws {
        MockURLProtocol.stub(function: "getBanner", body: Self.fillJSON)
        await configure()

        let result = try await sdk.fetchBanner(placement: "game_end")
        guard case .filled(let banner) = result else {
            return XCTFail("attendu : une bannière")
        }
        XCTAssertEqual(banner.token, "tok_1")
        XCTAssertTrue(banner.referralApplied)
        XCTAssertEqual(banner.clickURL?.absoluteString.contains("ref=A3F9C2"), true)
    }

    func testNoFillIsNotAnError() async throws {
        MockURLProtocol.stub(
            function: "getBanner",
            body: #"{"result":{"fill":false,"reason":"no_eligible_campaign"}}"#
        )
        await configure()

        let result = try await sdk.fetchBanner(placement: "game_end")
        guard case .empty(let reason) = result else {
            return XCTFail("attendu : aucune campagne")
        }
        XCTAssertEqual(reason, "no_eligible_campaign")
    }

    func testServerErrorIsSurfaced() async {
        MockURLProtocol.stub(
            function: "getBanner",
            body: #"{"error":"Application inconnue","code":101}"#,
            status: 400
        )
        await configure()

        do {
            _ = try await sdk.fetchBanner(placement: "game_end")
            XCTFail("une erreur serveur doit remonter")
        } catch let error as AppPubError {
            guard case .server(let code, let message) = error else {
                return XCTFail("erreur inattendue : \(error)")
            }
            XCTAssertEqual(code, 101)
            XCTAssertEqual(message, "Application inconnue")
        } catch {
            XCTFail("erreur inattendue : \(error)")
        }
    }

    // MARK: Télémétrie

    func testImpressionIsSentOncePerToken() async {
        MockURLProtocol.stub(function: "trackImpression", body: #"{"result":{"ok":true}}"#)
        await configure()

        await sdk.trackImpression(token: "tok_1")
        await sdk.trackImpression(token: "tok_1")
        await sdk.trackImpression(token: "tok_2")

        XCTAssertEqual(MockURLProtocol.callCount(for: "trackImpression"), 2)
    }

    func testClickIsSentOncePerToken() async {
        MockURLProtocol.stub(function: "trackClick", body: #"{"result":{"ok":true}}"#)
        await configure()

        await sdk.trackClick(token: "tok_1")
        await sdk.trackClick(token: "tok_1")

        XCTAssertEqual(MockURLProtocol.callCount(for: "trackClick"), 1)
    }

    func testNetworkFailureNeverThrowsAndQueues() async {
        MockURLProtocol.failNetwork(for: "trackImpression")
        await configure()

        await sdk.trackImpression(token: "tok_1")

        let count = await sdk.pendingCount
        XCTAssertEqual(count, 1, "l'événement doit être mis en file d'attente")
    }

    func testPendingEventsAreReplayedWhenNetworkReturns() async throws {
        MockURLProtocol.failNetwork(for: "trackImpression")
        await configure()
        await sdk.trackImpression(token: "tok_1")

        var count = await sdk.pendingCount
        XCTAssertEqual(count, 1)

        // Réseau rétabli
        MockURLProtocol.reset()
        MockURLProtocol.stub(function: "trackImpression", body: #"{"result":{"ok":true}}"#)
        await sdk.flushPending()

        count = await sdk.pendingCount
        XCTAssertEqual(count, 0)
        XCTAssertEqual(MockURLProtocol.callCount(for: "trackImpression"), 1)
    }

    func testDefinitiveErrorIsNotQueued() async {
        MockURLProtocol.stub(
            function: "trackImpression",
            body: #"{"error":"Jeton expiré","code":209}"#,
            status: 400
        )
        await configure()

        await sdk.trackImpression(token: "tok_1")

        let count = await sdk.pendingCount
        XCTAssertEqual(count, 0, "une erreur définitive ne doit pas être rejouée")
    }

    func testQueueIsCapped() async {
        MockURLProtocol.failNetwork(for: "trackImpression")
        await configure()

        for i in 0..<60 {
            await sdk.trackImpression(token: "tok_\(i)")
        }

        let count = await sdk.pendingCount
        XCTAssertLessThanOrEqual(count, 50)
    }

    // MARK: Confirmation groupée

    func testImpressionWaitsForNextBannerRequest() async throws {
        MockURLProtocol.stub(function: "getBanner", body: Self.fillJSON)
        await configure(batch: true)

        await sdk.trackImpression(token: "tok_1")
        XCTAssertEqual(MockURLProtocol.callCount(for: "trackImpression"), 0)
        var deferred = await sdk.deferredCount
        XCTAssertEqual(deferred, 1)

        _ = try await sdk.fetchBanner(placement: "home_bottom")
        let params = MockURLProtocol.lastParams(for: "getBanner")
        XCTAssertEqual(params?["impressions"] as? [String], ["tok_1"])
        deferred = await sdk.deferredCount
        XCTAssertEqual(deferred, 0)
    }

    func testNoImpressionsFieldWhenNothingPending() async throws {
        MockURLProtocol.stub(function: "getBanner", body: Self.fillJSON)
        await configure(batch: true)
        _ = try await sdk.fetchBanner(placement: "home_bottom")
        XCTAssertNil(MockURLProtocol.lastParams(for: "getBanner")?["impressions"])
    }

    func testFailedRequestKeepsImpressionsPending() async {
        MockURLProtocol.failNetwork(for: "getBanner")
        await configure(batch: true)
        await sdk.trackImpression(token: "tok_1")

        do {
            _ = try await sdk.fetchBanner(placement: "home_bottom")
            XCTFail("l'appel aurait dû échouer")
        } catch {}

        let deferred = await sdk.deferredCount
        XCTAssertEqual(deferred, 1)
    }

    func testFlushImpressionsSendsImmediately() async {
        MockURLProtocol.stub(function: "trackImpression", body: #"{"result":{"ok":true}}"#)
        await configure(batch: true)
        await sdk.trackImpression(token: "tok_1")
        await sdk.trackImpression(token: "tok_2")

        await sdk.flushImpressions()

        XCTAssertEqual(MockURLProtocol.callCount(for: "trackImpression"), 2)
        let deferred = await sdk.deferredCount
        XCTAssertEqual(deferred, 0)
    }

    func testPendingImpressionsAreSentAfterDelay() async throws {
        MockURLProtocol.stub(function: "trackImpression", body: #"{"result":{"ok":true}}"#)
        await configure(batch: true, flushDelay: 0.05)
        await sdk.trackImpression(token: "tok_1")

        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(MockURLProtocol.callCount(for: "trackImpression"), 1)
    }
}
