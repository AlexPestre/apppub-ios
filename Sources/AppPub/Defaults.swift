import Foundation

/// Valeurs publiques de la régie AppPub, communes à toutes les applications.
///
/// Aucune n'est un secret : l'App ID et la clé REST sont faits pour vivre dans
/// un binaire, et le relais `api.apppub.fr` transmet au serveur actuel. Toute
/// la logique sensible (sélection de campagne, budget, facturation) reste côté
/// serveur. Grâce à elles, un développeur n'a qu'une valeur à fournir : sa clé SDK.
public enum AppPubDefaults {

    /// App ID Back4App de la régie AppPub.
    public static let appId = "rE7LNgVNZvT3LBrAbRNjRbTTVEFbxy65ErlvS8Qw"

    /// Clé REST publique de la régie AppPub.
    public static let restApiKey = "q66FVNcYHdHiW6o2eJ8aQgOPkg09WI1NdzGMEXAy"

    /// Relais AppPub. Ne jamais mettre l'adresse de Back4App en dur : le jour où
    /// le serveur change d'hébergeur, seul le relais change, et les applications
    /// déjà publiées continuent de fonctionner.
    public static let serverURL = URL(string: "https://api.apppub.fr")!
}
