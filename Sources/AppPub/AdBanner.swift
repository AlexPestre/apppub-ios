#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

/// Bannière AppPub pour SwiftUI.
///
/// Enveloppe `AdBannerView`, ce qui évite de dupliquer la logique de visibilité
/// et de rafraîchissement — la partie la plus délicate à réécrire correctement.
///
/// ```swift
/// VStack {
///     ScoreBoard()
///     AdBanner(placement: "game_end")
/// }
/// ```
///
/// La vue s'efface entièrement quand aucune campagne n'est disponible : elle ne
/// réserve pas d'espace vide dans la mise en page.
@available(iOS 15.0, *)
public struct AdBanner: View {

    private let placement: String
    private let format: String?
    private let impressionDelay: TimeInterval
    private let autoRefresh: Bool

    private var onLoad: ((Banner) -> Void)?
    private var onNoFill: ((String?) -> Void)?
    private var onError: ((Error) -> Void)?
    private var onClick: ((Banner) -> Void)?

    @State private var size: CGSize = .zero

    public init(
        placement: String,
        format: String? = nil,
        impressionDelay: TimeInterval = 1.0,
        autoRefresh: Bool = true
    ) {
        self.placement = placement
        self.format = format
        self.impressionDelay = impressionDelay
        self.autoRefresh = autoRefresh
    }

    public var body: some View {
        Representable(
            placement: placement,
            format: format,
            impressionDelay: impressionDelay,
            autoRefresh: autoRefresh,
            onLoad: { banner in
                size = banner.displaySize
                onLoad?(banner)
            },
            onNoFill: { reason in
                size = .zero
                onNoFill?(reason)
            },
            onError: { error in
                size = .zero
                onError?(error)
            },
            onClick: { onClick?($0) }
        )
        .frame(height: size.height)
        .frame(maxWidth: size.width == 0 ? nil : size.width)
        .opacity(size.height == 0 ? 0 : 1)
    }

    // MARK: Modificateurs

    public func onLoad(_ action: @escaping (Banner) -> Void) -> AdBanner {
        var copy = self
        copy.onLoad = action
        return copy
    }

    public func onNoFill(_ action: @escaping (String?) -> Void) -> AdBanner {
        var copy = self
        copy.onNoFill = action
        return copy
    }

    public func onError(_ action: @escaping (Error) -> Void) -> AdBanner {
        var copy = self
        copy.onError = action
        return copy
    }

    public func onClick(_ action: @escaping (Banner) -> Void) -> AdBanner {
        var copy = self
        copy.onClick = action
        return copy
    }
}

/// Interne plutôt que privé : une propriété publique dont le type opaque repose
/// sur un type privé de fichier est refusée par le compilateur.
@available(iOS 15.0, *)
struct Representable: UIViewRepresentable {
    let placement: String
    let format: String?
    let impressionDelay: TimeInterval
    let autoRefresh: Bool
    let onLoad: (Banner) -> Void
    let onNoFill: (String?) -> Void
    let onError: (Error) -> Void
    let onClick: (Banner) -> Void

    func makeUIView(context: Context) -> AdBannerView {
        let view = AdBannerView(placement: placement, format: format)
        view.impressionDelay = impressionDelay
        view.autoRefresh = autoRefresh
        view.onLoad = onLoad
        view.onNoFill = onNoFill
        view.onError = onError
        view.onClick = onClick
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: AdBannerView, context: Context) {
        if view.placement != placement { view.placement = placement }
        view.format = format
        view.autoRefresh = autoRefresh
    }
}
#endif
