# Installer AppPub dans une app iOS — 5 minutes

AppPub affiche dans votre app une bannière vers les apps d'autres développeurs,
et la vôtre apparaît chez eux. Ce guide va de zéro à une bannière affichée.

**Il vous faut :** Xcode 15 ou plus, une app iOS 15 minimum, SwiftUI ou UIKit.

---

## Étape 1 — Créer votre app sur apppub.fr (2 min)

1. Allez sur **https://apppub.fr** et créez votre compte (*Inscription*).
2. Dans **Mon compte**, cliquez **Activer le compte éditeur**.
3. Dans **Mes applications**, cliquez **Ajouter une application** : nom,
   plateforme iOS, identifiant de bundle (ex. `com.vous.monapp`).
4. Ouvrez la fiche de l'app et copiez la **clé SDK**. Elle commence par `ap_`.

Un emplacement `home_bottom` est créé d'office. Vous pourrez en ajouter d'autres
(un par écran où la bannière apparaît) depuis la même fiche.

> La clé SDK n'est pas un secret : elle peut vivre dans votre code et dans Git.

---

## Étape 2 — Ajouter le paquet (1 min)

Dans Xcode : **File › Add Package Dependencies…**, collez l'adresse :

```
https://github.com/AlexPestre/apppub-ios
```

Règle de version : *Up to Next Major Version*, à partir de `0.3.0`.
Cochez la bibliothèque **AppPub** pour la cible de votre app, puis **Add Package**.

---

## Étape 3 — Démarrer AppPub (1 ligne)

Une fois, au lancement de l'app.

**SwiftUI :**

```swift
import SwiftUI
import AppPub

@main
struct MonApp: App {
    init() {
        AppPub.start(sdkKey: "ap_VOTRE_CLE")
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

**UIKit :** même ligne au début de
`application(_:didFinishLaunchingWithOptions:)`.

C'est tout : serveur, langue, pays et version de l'app sont déduits seuls.

---

## Étape 4 — Afficher la bannière (1 ligne)

Là où elle doit apparaître, avec la clé d'emplacement de votre fiche :

```swift
VStack {
    MonContenu()
    AdBanner(placement: "home_bottom")
}
```

**UIKit :**

```swift
let banner = AdBannerView(placement: "home_bottom")
banner.translatesAutoresizingMaskIntoConstraints = false
view.addSubview(banner)
NSLayoutConstraint.activate([
    banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
    banner.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
])
```

Sans campagne disponible, la bannière se masque et ne laisse pas de trou :
votre mise en page doit fonctionner avec ou sans elle.

---

## Étape 5 — Vérifier que ça marche (1 min)

1. Remplacez temporairement la ligne de l'étape 3 par :
   ```swift
   AppPub.start(sdkKey: "ap_VOTRE_CLE", debug: true)
   ```
2. Lancez l'app et regardez la console Xcode :
   - `"fill":true` → une bannière est servie, tout fonctionne ;
   - `"fill":false` avec `no_eligible_campaign` → l'installation est bonne, mais aucune campagne
     ne vise encore votre app ;
   - `Application désactivée` → votre app attend la validation de la régie
     (quelques heures en général) ;
   - `Application inconnue` → la clé SDK est mal copiée.
3. Remettez `debug: false` (ou supprimez-le) avant de publier.

Une impression n'est comptée que si la bannière reste visible une seconde,
app au premier plan. Les statistiques apparaissent dans la fiche de l'app sur
apppub.fr.

---

## Pour aller plus loin

- **Parrainage :** passez l'identifiant de l'utilisateur pour que les clics
  portent son code :
  ```swift
  AppPub.start(sdkKey: "ap_VOTRE_CLE", userId: utilisateur.id)
  await AppPub.shared.setReferral(code: codeDeParrainage)
  ```
- **Plusieurs emplacements :** créez-les sur apppub.fr (`game_end`, `menu`…)
  et utilisez leur clé dans `AdBanner(placement:)`.
- **App Store :** le SDK embarque son manifeste de confidentialité. Aucune
  demande App Tracking Transparency n'est nécessaire : pas d'IDFA, seulement
  un identifiant aléatoire effacé avec l'app.

La référence complète (rappels, rendu personnalisé, file d'attente hors ligne)
est dans le [README](README.md).

**Une question ?** alexandre@letsgrowapps.com, ou le Discord :
https://letsgrowapps.com/discord
