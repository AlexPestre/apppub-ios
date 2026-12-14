#if canImport(UIKit)
import UIKit

/// Bannière AppPub pour UIKit.
///
/// Cycle de vie : chargement → affichage → impression à la visibilité →
/// clic → télémétrie en tâche de fond → rafraîchissement.
///
/// ```swift
/// let banner = AdBannerView(placement: "game_end")
/// view.addSubview(banner)
/// ```
///
/// Les minuteries utilisent `Task` plutôt que `DispatchWorkItem` : la vue est
/// isolée au thread principal, et une fermeture `DispatchWorkItem` ne l'est pas —
/// le compilateur refuserait d'y toucher aux propriétés en mode concurrence stricte.
@MainActor
public final class AdBannerView: UIView {

    // MARK: Configuration

    /// Clé du placement, ex. `"game_end"`.
    public var placement: String {
        didSet { if placement != oldValue { reload() } }
    }

    /// Force un format, sinon celui configuré sur le placement.
    public var format: String?

    /// Durée de visibilité requise avant de compter l'impression.
    public var impressionDelay: TimeInterval = 1.0

    /// Désactive le rafraîchissement automatique.
    public var autoRefresh: Bool = true

    // MARK: Rappels

    public var onLoad: ((Banner) -> Void)?
    public var onNoFill: ((String?) -> Void)?
    public var onError: ((Error) -> Void)?
    public var onClick: ((Banner) -> Void)?

    // MARK: Interne

    private var banner: Banner?
    private var impressionSent = false

    /// Date du dernier remplissage réussi, pour savoir si la bannière est
    /// périmée au retour au premier plan.
    private var dateDernierRemplissage: Date?

    private let imageView = UIImageView()
    private let badgeLabel = UILabel()
    private let textStack = UIStackView()
    private let headlineLabel = UILabel()
    private let bodyLabel = UILabel()

    private var loadTask: Task<Void, Never>?
    private var imageTask: Task<Void, Never>?
    private var impressionTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    // Pas de `deinit` : accéder à des propriétés isolées au thread principal
    // depuis un `deinit` est refusé en mode concurrence stricte. Tout est annulé
    // dans `didMoveToWindow` quand la vue quitte l'écran.

    // MARK: Initialisation

    public init(placement: String, format: String? = nil) {
        self.placement = placement
        self.format = format
        super.init(frame: .zero)
        setUp()
        reload()
    }

    required init?(coder: NSCoder) {
        self.placement = ""
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        clipsToBounds = true
        isHidden = true // rien à montrer tant qu'aucune campagne n'est arrivée

        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        headlineLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        headlineLabel.numberOfLines = 1
        bodyLabel.font = .systemFont(ofSize: 12)
        bodyLabel.numberOfLines = 2
        bodyLabel.alpha = 0.8

        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.isHidden = true
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(headlineLabel)
        textStack.addArrangedSubview(bodyLabel)
        addSubview(textStack)

        // Mention légale : une publicité doit être identifiable comme telle.
        badgeLabel.text = " Pub "
        badgeLabel.font = .systemFont(ofSize: 9)
        badgeLabel.textColor = .white
        badgeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        badgeLabel.layer.cornerRadius = 2
        badgeLabel.layer.masksToBounds = true
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),

            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            badgeLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            badgeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
        isUserInteractionEnabled = true

        isAccessibilityElement = true
        accessibilityTraits = .link

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
    }

    // MARK: - Chargement

    /// Recharge immédiatement une bannière.
    public func reload() {
        guard !placement.isEmpty else { return }

        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await AppPub.shared.fetchBanner(
                    placement: self.placement,
                    format: self.format
                )
                guard !Task.isCancelled else { return }

                switch result {
                case .filled(let banner):
                    self.apply(banner)
                case .empty(let reason):
                    self.applyEmpty(reason: reason)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.isHidden = true
                self.onError?(error)
                self.scheduleRefresh(after: 60)
            }
        }
    }

    private func apply(_ banner: Banner) {
        self.banner = banner
        self.impressionSent = false
        self.dateDernierRemplissage = Date()

        accessibilityLabel = banner.altText ?? banner.headline ?? "Publicité"
        accessibilityHint = banner.ctaLabel

        if let url = banner.imageURL {
            textStack.isHidden = true
            imageView.isHidden = false
            loadImage(from: url)
        } else {
            imageView.isHidden = true
            textStack.isHidden = false
            headlineLabel.text = banner.headline
            headlineLabel.isHidden = banner.headline == nil
            bodyLabel.text = banner.body
            bodyLabel.isHidden = banner.body == nil
        }

        isHidden = false
        invalidateIntrinsicContentSize()
        onLoad?(banner)

        armImpression()
        scheduleRefresh(after: banner.refreshSeconds ?? 60)
    }

    private func applyEmpty(reason: String?) {
        banner = nil
        isHidden = true
        invalidateIntrinsicContentSize()
        onNoFill?(reason)
        // Pas de campagne : on retente moins souvent que le rythme nominal.
        scheduleRefresh(after: 120)
    }

    private func loadImage(from url: URL) {
        imageTask?.cancel()
        imageTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled,
                  let image = UIImage(data: data)
            else { return }
            self?.imageView.image = image
        }
    }

    private func scheduleRefresh(after seconds: Double) {
        refreshTask?.cancel()
        guard autoRefresh else { return }

        let delay = max(10, seconds)
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }

    // MARK: - Impression
    //
    // Une impression n'est comptée que si la bannière est dans une fenêtre
    // visible, que l'application est au premier plan, et que les deux conditions
    // tiennent `impressionDelay`. Sans ça on compterait des affichages que
    // personne n'a vus — vue hors écran, application en arrière-plan.

    private var isTrulyVisible: Bool {
        guard !isHidden, alpha > 0.01, let window else { return false }
        guard UIApplication.shared.applicationState == .active else { return false }

        // La vue est-elle réellement dans les limites de la fenêtre ?
        let frameInWindow = convert(bounds, to: window)
        return window.bounds.intersects(frameInWindow)
    }

    private func armImpression() {
        impressionTask?.cancel()
        guard let banner, !impressionSent, isTrulyVisible else { return }

        let delay = impressionDelay
        impressionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isTrulyVisible, !self.impressionSent else {
                return
            }
            self.impressionSent = true
            await AppPub.shared.trackImpression(token: banner.token)
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            // Vue retirée de l'écran : ni impression, ni rafraîchissement, ni
            // téléchargement. Une bannière invisible ne doit rien coûter.
            impressionTask?.cancel()
            refreshTask?.cancel()
            imageTask?.cancel()
            loadTask?.cancel()
        } else {
            armImpression()
            if banner == nil { reload() }
        }
    }

    /// Durée au-delà de laquelle une bannière est considérée comme périmée.
    private static let peremption: TimeInterval = 30

    @objc private func appDidBecomeActive() {
        armImpression()

        // Le compte à rebours de `scheduleRefresh` repose sur `Task.sleep`, qui
        // ne progresse pas pendant que l'application est suspendue. Au retour au
        // premier plan, plus aucun rechargement n'est donc prévu : sans ce
        // rappel, une bannière absente le reste indéfiniment, et une bannière
        // ancienne n'est jamais renouvelée.
        let perimee = dateDernierRemplissage
            .map { Date().timeIntervalSince($0) > Self.peremption } ?? true
        if banner == nil || perimee {
            reload()
        }
    }
    @objc private func appWillResignActive() {
        impressionTask?.cancel()
        // Les impressions vues partent maintenant : la prochaine bannière, qui
        // les aurait emportées, ne viendra peut-être jamais.
        Task { await AppPub.shared.flushImpressions() }
    }

    // MARK: - Clic

    @objc private func handleTap() {
        guard let banner, let url = banner.clickURL else { return }

        onClick?(banner)

        // L'ouverture d'abord, la télémétrie ensuite : l'utilisateur n'attend jamais.
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            if !success {
                self?.onError?(AppPubError.network("impossible d'ouvrir \(url)"))
            }
        }

        Task { await AppPub.shared.trackClick(token: banner.token) }
    }

    // MARK: - Mise en page

    public override var intrinsicContentSize: CGSize {
        guard let banner else {
            return CGSize(width: UIView.noIntrinsicMetric, height: 0)
        }
        return banner.displaySize
    }
}
#endif
