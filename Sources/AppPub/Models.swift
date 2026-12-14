import Foundation

/// Types publics du SDK AppPub.

public enum AppPubPlatform: String, Sendable {
    case ios
    case android
    case web
    case other
}

/// Configuration du SDK, fournie une fois au démarrage.
public struct AppPubConfig: Sendable {

    /// Clé publique de la PublisherApp, créée depuis l'app web AppPub.
    public var sdkKey: String

    /// App ID Back4App de la régie. Par défaut `AppPubDefaults.appId` : inutile de le fournir.
    public var appId: String

    /// Clé REST de la régie. Par défaut `AppPubDefaults.restApiKey` : inutile de la fournir.
    public var restApiKey: String

    /// Adresse du serveur. Par défaut le relais `https://api.apppub.fr`.
    public var serverURL: URL

    /// Identifiant utilisateur côté app hôte. Doit correspondre au `referrerId` ReferralKit.
    public var externalUserId: String?

    /// Code de parrainage connu au démarrage. Modifiable ensuite via `setReferral`.
    public var referralCode: String?

    /// Étiquette de reporting, rapproche AppPub et ReferralKit.
    public var programKey: String?

    /// Version de l'application hôte. Par défaut, lue dans le bundle.
    public var appVersion: String?

    /// Code pays ISO à deux lettres, ex. `"FR"`. Par défaut, déduit de la locale.
    public var country: String?

    /// Langue, ex. `"fr-FR"`. Par défaut, déduite de la locale.
    public var language: String?

    /// Délai maximum d'un appel réseau.
    public var timeout: TimeInterval

    /// Active les traces de diagnostic.
    public var debug: Bool

    public init(
        sdkKey: String,
        appId: String = AppPubDefaults.appId,
        restApiKey: String = AppPubDefaults.restApiKey,
        serverURL: URL = AppPubDefaults.serverURL,
        externalUserId: String? = nil,
        referralCode: String? = nil,
        programKey: String? = nil,
        appVersion: String? = nil,
        country: String? = nil,
        language: String? = nil,
        timeout: TimeInterval = 5,
        debug: Bool = false
    ) {
        self.sdkKey = sdkKey
        self.appId = appId
        self.restApiKey = restApiKey
        self.serverURL = serverURL
        self.externalUserId = externalUserId
        self.referralCode = referralCode
        self.programKey = programKey
        self.appVersion = appVersion
            ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        self.country = country ?? Self.currentRegionCode()
        self.language = language ?? Self.currentLanguageCode()
        self.timeout = timeout
        self.debug = debug
    }

    /// `regionCode` est déprécié depuis iOS 16 au profit de `region`.
    private static func currentRegionCode() -> String? {
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, *) {
            return Locale.current.region?.identifier.uppercased()
        }
        return Locale.current.regionCode?.uppercased()
    }

    /// Langue à annoncer au serveur publicitaire.
    ///
    /// On prend d'abord la localisation que l'application a réellement retenue,
    /// et non la langue préférée du système. Les deux diffèrent dès que la
    /// langue de l'utilisateur n'est pas traduite dans l'app : un iPhone en
    /// néerlandais afficherait l'interface dans la langue de repli, alors que
    /// `Locale.preferredLanguages` annoncerait « nl ». La bannière servie serait
    /// alors dans une langue différente de celle de l'écran.
    ///
    /// Repli sur la préférence système si le bundle ne répond rien.
    private static func currentLanguageCode() -> String? {
        Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first
    }
}

// MARK: - Réponse de serving

public struct BannerAsset: Codable, Sendable, Equatable {
    public let url: String?
    public let width: Double?
    public let height: Double?
}

#if canImport(CoreGraphics)
import CoreGraphics

extension Banner {
    /// Taille d'affichage en points.
    ///
    /// Priorité à la taille de l'emplacement (`width`/`height`). À défaut, on
    /// reprend les proportions de l'image en la ramenant à 50 pt de haut : ses
    /// dimensions sont en pixels (souvent @2x/@3x), les utiliser telles quelles
    /// donnerait une bannière deux à trois fois trop grande.
    public var displaySize: CGSize {
        if let w = width, let h = height, w > 0, h > 0 {
            return CGSize(width: w, height: h)
        }
        if let iw = image.width, let ih = image.height, iw > 0, ih > 0 {
            return CGSize(width: 50 * iw / ih, height: 50)
        }
        return CGSize(width: 320, height: 50)
    }
}
#endif

/// Bannière à afficher, telle que renvoyée par `getBanner`.
public struct Banner: Codable, Sendable, Equatable {
    public let token: String
    public let campaignId: String
    public let creativeId: String
    public let placementId: String
    public let format: String?
    public let image: BannerAsset
    public let width: Double?
    public let height: Double?
    public let altText: String?
    public let headline: String?
    public let body: String?
    public let ctaLabel: String?

    /// URL de destination, code de parrainage déjà inclus. Prête à être ouverte.
    public let clickUrl: String
    public let referralApplied: Bool
    public let referralSource: String?
    public let refreshSeconds: Double?
    public let servedAt: String?

    public var clickURL: URL? { URL(string: clickUrl) }
    public var imageURL: URL? { image.url.flatMap(URL.init(string:)) }
}

/// Résultat d'une demande de bannière.
public enum BannerResult: Sendable, Equatable {
    case filled(Banner)
    /// Aucune campagne éligible. `reason` aide au diagnostic côté serveur.
    case empty(reason: String?)
}

/// Décodage tolérant de la réponse `getBanner`, dont la forme dépend de `fill`.
struct BannerEnvelope: Decodable {
    let fill: Bool
    let reason: String?
    let banner: Banner?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fill = try container.decodeIfPresent(Bool.self, forKey: .fill) ?? false
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        // `try` ne peut pas apparaître à droite d'un opérateur ternaire.
        if fill {
            banner = try Banner(from: decoder)
        } else {
            banner = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case fill, reason
    }

    var result: BannerResult {
        if let banner { return .filled(banner) }
        return .empty(reason: reason)
    }
}

// MARK: - Erreurs

public enum AppPubError: Error, LocalizedError, Sendable {
    /// `configure` n'a pas été appelé.
    case notConfigured
    /// Réseau indisponible ou délai dépassé — l'appel vaut la peine d'être retenté.
    case network(String)
    /// Le serveur a refusé l'appel — inutile de retenter tel quel.
    case server(code: Int, message: String)
    /// Réponse illisible.
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "AppPub : appelez AppPub.shared.configure(...) avant toute autre méthode."
        case .network(let message):
            return "AppPub : réseau indisponible — \(message)"
        case .server(let code, let message):
            return "AppPub : erreur serveur \(code) — \(message)"
        case .decoding(let message):
            return "AppPub : réponse illisible — \(message)"
        }
    }

    /// Vrai si un nouvel essai a une chance d'aboutir.
    var isRetriable: Bool {
        switch self {
        case .network:
            return true
        case .server(let code, _):
            // 5xx et 429 : surcharge passagère. 4xx : erreur d'appel, définitive.
            return code >= 500 || code == 429
        case .notConfigured, .decoding:
            return false
        }
    }
}
