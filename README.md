# AppPub — SDK Swift

Bannière publicitaire pour iOS, avec injection du code de parrainage dans le
lien de destination.

**iOS 15 minimum**, Swift 5.9. Aucune dépendance externe.

---

## Installation

Dans Xcode : *File > Add Package Dependencies… > Add Local…* et choisir le
dossier `sdk/swift`.

Ou dans un `Package.swift` :

```swift
.package(path: "../AppPub/sdk/swift")
```

---

## Configuration

Une fois, au démarrage — typiquement dans `App.init()` ou
`application(_:didFinishLaunchingWithOptions:)`.

```swift
import AppPub

Task {
    await AppPub.shared.configure(
        AppPubConfig(
            sdkKey: "ap_…",        // créé depuis l'app web AppPub
            appId: "rE7LNg…",      // App ID Back4App de l'app AppPub
            restApiKey: "…",       // REST API key Back4App
            serverURL: URL(string: "https://api-pub.ap-ce.com")!,
            externalUserId: currentUser?.id
        )
    )
}
```

`appVersion`, `country` et `language` sont déduits automatiquement du bundle et
de la locale — inutile de les fournir.

**`serverURL` : toujours le relais `https://api-pub.ap-ce.com`**, jamais
l'adresse de Back4App en dur. Le relais transmet à Back4App aujourd'hui ; le
jour où le backend change d'hébergeur, seule sa destination change, et les
versions déjà publiées de l'app continuent de fonctionner.

Aucune de ces valeurs n'est un secret : le `sdkKey` et la REST API key sont
conçus pour vivre dans un binaire. Toute la logique sensible — sélection de
campagne, budget, facturation — reste côté serveur.

---

## Affichage

### SwiftUI

```swift
import AppPub

struct GameOverView: View {
    var body: some View {
        VStack {
            ScoreBoard()
            AdBanner(placement: "game_end")
        }
    }
}
```

La vue s'efface entièrement quand aucune campagne n'est disponible — elle ne
réserve pas d'espace vide dans la mise en page.

Avec des rappels :

```swift
AdBanner(placement: "game_end")
    .onLoad { banner in print("campagne \(banner.campaignId)") }
    .onNoFill { reason in print("rien à afficher : \(reason ?? "—")") }
    .onClick { _ in analytics.log("ad_click") }
```

### UIKit

```swift
let banner = AdBannerView(placement: "game_end")
banner.translatesAutoresizingMaskIntoConstraints = false
view.addSubview(banner)

NSLayoutConstraint.activate([
    banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
    banner.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
])
```

La vue reste masquée tant qu'aucune campagne n'est arrivée, et se dimensionne
seule via `intrinsicContentSize`.

---

## Parrainage

Le SDK n'appelle **jamais** ReferralKit. C'est votre application qui obtient le
code, comme elle veut, et le lui transmet.

```swift
// après connexion, quand le code est connu
let response = try await ReferralKit.generateReferralCode(referrerId: user.id, programKey: …)
await AppPub.shared.setReferral(code: response.code)

// à la déconnexion
await AppPub.shared.clearReferral()
```

`setReferral` est appelable à tout moment. Les bannières déjà affichées gardent
leur URL ; les suivantes intègrent le nouveau code. Le SDK persiste la dernière
valeur connue et la réutilise au lancement suivant.

**Sans code, tout fonctionne quand même** : la bannière s'affiche et le clic part
sans paramètre `ref`. C'est le comportement normal au premier lancement, avant
connexion.

Le mode d'injection (`?ref=CODE` ou code dans le chemin) se règle campagne par
campagne dans l'app web AppPub, pas ici.

---

## Ce qui se passe au clic

L'URL de destination est calculée **par le serveur au moment de l'affichage**,
code de parrainage inclus. Au clic, le SDK ouvre l'URL immédiatement, puis envoie
la télémétrie en tâche de fond. L'utilisateur n'attend jamais le réseau.

Si la télémétrie échoue (réseau coupé), elle est mise en file d'attente et
rejouée au prochain appel réussi. File plafonnée à 50 événements, 3 tentatives
par événement.

---

## Comptage des impressions

Une impression n'est envoyée que si, pendant une seconde continue :

- la vue est dans une fenêtre,
- son cadre coupe réellement les limites de cette fenêtre,
- l'application est au premier plan.

Sans ces conditions, on compterait des affichages que personne n'a vus. Le délai
est réglable via `impressionDelay`.

Quand la vue quitte l'écran, tout s'arrête : impression, rafraîchissement,
téléchargement d'image. Une bannière invisible ne consomme ni réseau ni batterie.

### Une requête par bannière

Depuis la 0.2, la confirmation d'affichage ne part pas seule : elle accompagne
la demande de bannière suivante (champ `impressions` de `getBanner`). Une
bannière coûte ainsi une requête serveur au lieu de deux, ce qui compte avec les
quotas Back4App.

Les confirmations en attente partent seules :

- quand l'app passe en arrière-plan (`AdBannerView` appelle `flushImpressions()`) ;
- au bout de 90 secondes sans nouvelle demande ;
- dès que 10 sont en attente.

Pour revenir à l'envoi immédiat (backend antérieur à la 0.2) :
`await AppPub.shared.setBatchImpressions(false)`.

---

## Vie privée

L'identifiant de terminal est un `UUID` aléatoire stocké dans `UserDefaults` —
ni IDFA, ni `identifierForVendor`, ni empreinte matérielle. Il disparaît avec les
données de l'application.

`UserDefaults` plutôt que le trousseau est un choix délibéré : le trousseau
survit à la désinstallation, ce qui ferait de cet identifiant un traceur
persistant.

Conséquence pratique : **pas de demande App Tracking Transparency** à faire pour
ce SDK, au prix d'un comptage d'utilisateurs uniques approximatif après
réinstallation.

---

## API

| Membre | Rôle |
|---|---|
| `AppPub.shared.configure(_:storage:session:)` | Initialise le SDK. Une fois. |
| `AppPub.shared.setReferral(code:programKey:)` | Déclare le code de parrainage. |
| `AppPub.shared.clearReferral()` | Efface le code. |
| `AppPub.shared.setExternalUserId(_:)` | Met à jour l'identifiant utilisateur. |
| `AppPub.shared.fetchBanner(placement:format:)` | Demande une bannière (rendu personnalisé). |
| `AppPub.shared.trackImpression(token:)` | Confirme un affichage. |
| `AppPub.shared.trackClick(token:)` | Enregistre un clic. |
| `AdBanner` | Vue SwiftUI. |
| `AdBannerView` | Vue UIKit. |

`trackImpression` et `trackClick` sont idempotents par jeton et ne lèvent jamais
d'erreur — appelez-les sans `try`.

### Rendu personnalisé

```swift
let result = try await AppPub.shared.fetchBanner(placement: "game_end")

switch result {
case .filled(let banner):
    // afficher banner.imageURL
    await AppPub.shared.trackImpression(token: banner.token)   // quand c'est visible
    // au clic : ouvrir banner.clickURL, puis
    await AppPub.shared.trackClick(token: banner.token)

case .empty(let reason):
    break   // rien à afficher
}
```

---

## Tests

```bash
cd sdk/swift
swift test
```

24 tests couvrent le cœur avec un `URLProtocol` simulé : paramètres envoyés,
décodage du fill et du no-fill, déduplication par jeton, file d'attente hors
ligne, plafonnement et confirmation groupée des impressions. Aucun appel réseau
réel.
