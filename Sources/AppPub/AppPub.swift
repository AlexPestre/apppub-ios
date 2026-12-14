import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// SDK AppPub — bannières publicitaires avec injection du code de parrainage.
///
/// Point d'entrée unique. `actor` plutôt que classe verrouillée : l'état muté
/// (code de parrainage, jetons déjà vus, file d'attente) est manipulé depuis le
/// thread principal comme depuis des tâches de fond, et le compilateur garantit
/// ici l'absence de course.
///
/// ```swift
/// AppPub.start(sdkKey: "ap_…")          // une ligne, au démarrage
/// AdBanner(placement: "home")           // là où la bannière doit apparaître
/// ```
public actor AppPub {

    public static let shared = AppPub()

    public static let version = "0.3.0"

    // MARK: État

    private var config: AppPubConfig?
    private var client: ParseClient?
    private var storage: AppPubStorage = UserDefaultsStorage()

    private var deviceId: String?
    private var referralCode: String?
    private var programKey: String?

    /// Jetons déjà transmis, pour ne pas compter deux fois le même événement.
    private var seenImpressions: Set<String> = []
    private var seenClicks: Set<String> = []

    /// Événements de télémétrie non transmis, rejoués au prochain appel réussi.
    private var pending: [PendingEvent] = []

    private static let maxPending = 50
    private static let maxAttempts = 3

    /// Impressions vues, confirmées avec la prochaine demande de bannière :
    /// une requête serveur par bannière au lieu de deux.
    private var deferredImpressions: [String] = []
    private var deferredFlushTask: Task<Void, Never>?

    /// Regroupement des confirmations d'affichage (activé par défaut).
    public private(set) var batchImpressions = true
    /// Délai maximal avant d'envoyer seules les confirmations en attente.
    private var deferredFlushDelay: TimeInterval = 90

    /// Le serveur traite au plus 10 confirmations par demande de bannière.
    private static let maxDeferred = 10

    private struct PendingEvent {
        let function: String
        let params: [String: Any?]
        var attempts: Int
    }

    init() {}

    // MARK: - Cycle de vie

    /// Initialise le SDK. À appeler une fois, au démarrage de l'application.
    ///
    /// - Parameter storage: injectable pour les tests. Par défaut `UserDefaults`.
    /// - Parameter session: injectable pour les tests.
    public func configure(
        _ config: AppPubConfig,
        storage: AppPubStorage? = nil,
        session: URLSession? = nil
    ) {
        self.config = config
        if let storage { self.storage = storage }

        self.client = ParseClient(
            appId: config.appId,
            restApiKey: config.restApiKey,
            serverURL: config.serverURL,
            timeout: config.timeout,
            debug: config.debug,
            session: session
        )

        self.deviceId = self.storage.deviceId()

        // Le code passé à configure gagne sur celui persisté : l'app hôte fait foi.
        if let provided = config.referralCode, !provided.isEmpty {
            setReferral(code: provided, programKey: config.programKey)
        } else {
            self.referralCode = self.storage.string(for: StorageKey.referralCode)
            self.programKey = config.programKey ?? self.storage.string(for: StorageKey.programKey)
        }
    }

    public var isConfigured: Bool { client != nil }

    /// Démarre AppPub en une ligne, au lancement de l'application.
    ///
    /// ```swift
    /// AppPub.start(sdkKey: "ap_…")
    /// ```
    ///
    /// La clé SDK se trouve sur apppub.fr, dans la fiche de l'application.
    /// Tout le reste (serveur, langue, pays, version de l'app) est déduit.
    ///
    /// - Parameters:
    ///   - sdkKey: clé de l'application, de la forme `ap_…`.
    ///   - userId: identifiant de l'utilisateur dans l'app, pour le parrainage. Facultatif.
    ///   - debug: affiche le détail des échanges dans la console.
    @discardableResult
    public static func start(sdkKey: String, userId: String? = nil, debug: Bool = false) -> Task<Void, Never> {
        Task {
            await shared.configure(AppPubConfig(sdkKey: sdkKey, externalUserId: userId, debug: debug))
        }
    }

    // MARK: - Parrainage

    /// Déclare le code de parrainage de l'utilisateur courant.
    ///
    /// Appelable à tout moment — au démarrage, après la connexion, après un
    /// changement de compte. Les bannières déjà affichées gardent leur URL ;
    /// les suivantes intègrent le nouveau code.
    ///
    /// L'application hôte reste seule responsable de l'obtention du code, via
    /// ReferralKit ou son propre backend. Le SDK ne fait que le transporter.
    public func setReferral(code: String?, programKey: String? = nil) {
        let normalized = (code?.isEmpty == false) ? code : nil
        referralCode = normalized
        storage.set(normalized, for: StorageKey.referralCode)

        if let programKey {
            self.programKey = programKey
            storage.set(programKey, for: StorageKey.programKey)
        }
    }

    /// Efface le code, typiquement à la déconnexion.
    public func clearReferral() {
        referralCode = nil
        storage.set(nil, for: StorageKey.referralCode)
    }

    public var currentReferralCode: String? { referralCode }

    /// Met à jour l'identifiant utilisateur sans reconfigurer le SDK.
    public func setExternalUserId(_ externalUserId: String?) {
        config?.externalUserId = externalUserId
    }

    public var currentDeviceId: String? { deviceId }

    // MARK: - Serving

    /// Demande une bannière pour un emplacement.
    ///
    /// - Throws: `AppPubError` en cas d'erreur réseau ou serveur. Une absence de
    ///   campagne n'est pas une erreur : elle est renvoyée sous `.empty`.
    public func fetchBanner(placement: String, format: String? = nil) async throws -> BannerResult {
        guard let client, let config else { throw AppPubError.notConfigured }

        // Les impressions en attente partent avec cette demande. En cas d'échec,
        // elles sont remises en attente pour la suivante.
        let confirmations = takeDeferred()

        let envelope: BannerEnvelope
        do {
            envelope = try await client.call("getBanner", params: [
                "impressions": confirmations.isEmpty ? nil : (confirmations as Any),
                "sdkKey": config.sdkKey,
                "placement": placement,
                "format": format,
                "deviceId": deviceId,
                "platform": AppPubPlatform.ios.rawValue,
                "osVersion": Self.osVersion,
                "appVersion": config.appVersion,
                "sdkVersion": Self.version,
                "country": config.country,
                "language": config.language,
                "externalUserId": config.externalUserId,
                "referralCode": referralCode
            ])
        } catch {
            restoreDeferred(confirmations)
            throw error
        }

        // Un appel réussi prouve que le réseau est revenu : on vide la file.
        Task { await flushPending() }

        return envelope.result
    }

    // MARK: - Télémétrie

    /// Confirme l'affichage d'une bannière.
    ///
    /// À appeler quand elle est réellement visible, pas au montage de la vue.
    /// Idempotent par jeton, et ne lève jamais d'erreur réseau.
    public func trackImpression(token: String) async {
        guard config != nil, !seenImpressions.contains(token) else { return }
        seenImpressions.insert(token)

        if batchImpressions {
            deferredImpressions.append(token)
            if deferredImpressions.count >= Self.maxDeferred {
                await flushImpressions()
            } else {
                armDeferredFlush()
            }
            return
        }

        await sendImpression(token)
    }

    /// Active ou désactive le regroupement des confirmations d'affichage.
    ///
    /// À désactiver uniquement face à un backend AppPub antérieur à la 0.2,
    /// qui ignore le champ `impressions` de getBanner.
    public func setBatchImpressions(_ enabled: Bool, flushDelay: TimeInterval = 90) {
        batchImpressions = enabled
        deferredFlushDelay = max(flushDelay, 0)
    }

    /// Envoie tout de suite les impressions en attente, une par une.
    ///
    /// `AdBannerView` l'appelle au passage en arrière-plan.
    public func flushImpressions() async {
        let tokens = takeDeferred()
        for token in tokens {
            await sendImpression(token)
        }
    }

    /// Impressions vues mais pas encore transmises.
    public var deferredCount: Int { deferredImpressions.count }

    private func takeDeferred() -> [String] {
        deferredFlushTask?.cancel()
        deferredFlushTask = nil
        let taken = Array(deferredImpressions.prefix(Self.maxDeferred))
        deferredImpressions.removeFirst(taken.count)
        return taken
    }

    private func restoreDeferred(_ tokens: [String]) {
        guard !tokens.isEmpty else { return }
        deferredImpressions = tokens + deferredImpressions
        armDeferredFlush()
    }

    private func armDeferredFlush() {
        guard deferredFlushTask == nil, !deferredImpressions.isEmpty else { return }
        let nanoseconds = UInt64(deferredFlushDelay * 1_000_000_000)
        deferredFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            await self?.deferredFlushFired()
        }
    }

    private func deferredFlushFired() async {
        deferredFlushTask = nil
        await flushImpressions()
    }

    private func sendImpression(_ token: String) async {
        guard let config else { return }
        await send("trackImpression", params: [
            "sdkKey": config.sdkKey,
            "token": token,
            "platform": AppPubPlatform.ios.rawValue,
            "country": config.country
        ])
    }

    /// Enregistre un clic.
    ///
    /// Purement informatif : l'URL à ouvrir est déjà connue de la vue, cet appel
    /// ne doit jamais retarder l'ouverture du lien.
    public func trackClick(token: String) async {
        guard let config, !seenClicks.contains(token) else { return }
        seenClicks.insert(token)

        await send("trackClick", params: [
            "sdkKey": config.sdkKey,
            "token": token,
            "externalUserId": config.externalUserId,
            "referralCode": referralCode,
            "platform": AppPubPlatform.ios.rawValue,
            "country": config.country
        ])
    }

    /// Envoie un événement, ou le met en file d'attente si le réseau est coupé.
    private func send(_ function: String, params: [String: Any?]) async {
        guard let client else { return }
        do {
            try await client.callIgnoringResult(function, params: params)
            await flushPending()
        } catch let error as AppPubError {
            if error.isRetriable {
                enqueue(PendingEvent(function: function, params: params, attempts: 1))
            }
            // Une erreur définitive (jeton expiré, app désactivée) ne se rejoue pas.
            if config?.debug == true {
                print("[AppPub] \(function) échoué : \(error.localizedDescription)")
            }
        } catch {
            if config?.debug == true {
                print("[AppPub] \(function) échoué : \(error)")
            }
        }
    }

    private func enqueue(_ event: PendingEvent) {
        if pending.count >= Self.maxPending { pending.removeFirst() }
        pending.append(event)
    }

    /// Rejoue les événements en attente. Silencieux par construction.
    public func flushPending() async {
        guard let client, !pending.isEmpty else { return }

        let queue = pending
        pending = []

        for event in queue {
            do {
                try await client.callIgnoringResult(event.function, params: event.params)
            } catch let error as AppPubError where error.isRetriable {
                if event.attempts < Self.maxAttempts {
                    enqueue(PendingEvent(
                        function: event.function,
                        params: event.params,
                        attempts: event.attempts + 1
                    ))
                }
            } catch {
                // Erreur définitive : on abandonne cet événement.
            }
        }
    }

    public var pendingCount: Int { pending.count }

    /// Réinitialisation complète — utilisée par les tests.
    public func reset() {
        config = nil
        client = nil
        storage = MemoryStorage()
        deviceId = nil
        referralCode = nil
        programKey = nil
        seenImpressions = []
        seenClicks = []
        pending = []
        deferredFlushTask?.cancel()
        deferredFlushTask = nil
        deferredImpressions = []
        batchImpressions = true
        deferredFlushDelay = 90
    }

    // MARK: - Divers

    private static var osVersion: String {
        #if canImport(UIKit)
        return UIDevice.current.systemVersion
        #else
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        #endif
    }
}
