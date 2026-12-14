import Foundation

/// Persistance du SDK.
///
/// Le protocole permet d'injecter un stockage en mémoire dans les tests, sans
/// polluer les `UserDefaults` de la machine de développement.
///
/// Les implémentations doivent être sûres vis-à-vis de la concurrence : le SDK
/// les manipule depuis un `actor`, mais rien n'empêche l'application hôte de
/// partager la même instance ailleurs.
public protocol AppPubStorage: AnyObject {
    func string(for key: String) -> String?
    func set(_ value: String?, for key: String)
}

enum StorageKey {
    static let deviceId = "com.apppub.deviceId"
    static let referralCode = "com.apppub.referralCode"
    static let programKey = "com.apppub.programKey"
}

/// Stockage par défaut : `UserDefaults`.
///
/// Choisi plutôt que le trousseau à dessein : le trousseau survit à la
/// désinstallation, ce qui ferait de `deviceId` un identifiant persistant —
/// exactement ce qu'on veut éviter côté vie privée.
public final class UserDefaultsStorage: AppPubStorage, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func string(for key: String) -> String? {
        defaults.string(forKey: key)
    }

    public func set(_ value: String?, for key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// Stockage en mémoire, pour les tests.
public final class MemoryStorage: AppPubStorage, @unchecked Sendable {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    public init() {}

    public func string(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    public func set(_ value: String?, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if let value {
            values[key] = value
        } else {
            values.removeValue(forKey: key)
        }
    }
}

extension AppPubStorage {
    /// Identifiant de terminal, généré une fois puis persisté.
    ///
    /// Anonyme par construction : ni IDFA, ni `identifierForVendor`, ni empreinte
    /// matérielle. Un simple UUID, effacé avec les données de l'application.
    /// Cela évite la demande App Tracking Transparency, au prix d'un comptage
    /// d'utilisateurs uniques approximatif après réinstallation.
    func deviceId() -> String {
        if let existing = string(for: StorageKey.deviceId) {
            return existing
        }
        let generated = UUID().uuidString.lowercased()
        set(generated, for: StorageKey.deviceId)
        return generated
    }
}
