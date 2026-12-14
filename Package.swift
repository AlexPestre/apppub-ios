// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AppPub",
    // iOS 15 minimum : le SDK utilise `URLSession.data(for:)`, l'API async
    // native, plutôt que d'envelopper l'ancienne API à base de callbacks.
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
        .tvOS(.v15)
    ],
    products: [
        .library(name: "AppPub", targets: ["AppPub"])
    ],
    targets: [
        .target(
            name: "AppPub",
            path: "Sources/AppPub",
            // Manifeste de confidentialité : obligatoire pour la soumission App Store.
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "AppPubTests",
            dependencies: ["AppPub"],
            path: "Tests/AppPubTests"
        )
    ]
)
