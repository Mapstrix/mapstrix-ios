#if canImport(UIKit) && canImport(MapLibre)
import MapstrixCoreNavigation
import MapstrixMaps
import UIKit

/// Settings for `NavigationViewController`, like MapboxNavigation's `NavigationOptions`.
public struct NavigationOptions {
    /// Supply your own service; by default one is created from the route response.
    public var navigationService: NavigationService?
    /// Drive the route with simulated locations when the default service is created.
    public var simulationMode: SimulationMode
    /// Map style; defaults to light or dark following the system appearance.
    public var styleURI: StyleURI?

    public init(navigationService: NavigationService? = nil, simulationMode: SimulationMode = .never, styleURI: StyleURI? = nil) {
        self.navigationService = navigationService
        self.simulationMode = simulationMode
        self.styleURI = styleURI
    }
}

/// Receives events from `NavigationViewController`, like MapboxNavigation's `NavigationViewControllerDelegate`.
/// Every method has a default. Called on the main queue.
public protocol NavigationViewControllerDelegate: AnyObject {
    /// The user tapped the end button (`canceled == true`) or the trip ended. Default: dismiss the controller.
    func navigationViewControllerDidDismiss(_ navigationViewController: NavigationViewController, byCanceling canceled: Bool)
    /// Return false to stay on the finished leg instead of moving to the next one.
    func navigationViewController(_ navigationViewController: NavigationViewController, didArriveAt waypoint: Waypoint) -> Bool
    func navigationViewController(_ navigationViewController: NavigationViewController, didUpdate progress: RouteProgress, with location: CLLocation, rawLocation: CLLocation)
    /// A known road closure is close ahead on the route. Called once for each.
    func navigationViewController(_ navigationViewController: NavigationViewController, didApproach roadClosure: UpcomingRoadClosure)
    func navigationViewController(_ navigationViewController: NavigationViewController, willRerouteFrom location: CLLocation?)
    func navigationViewController(_ navigationViewController: NavigationViewController, didRerouteAlong route: Route)
    func navigationViewController(_ navigationViewController: NavigationViewController, didFailToRerouteWith error: Error)
}

public extension NavigationViewControllerDelegate {
    func navigationViewControllerDidDismiss(_ navigationViewController: NavigationViewController, byCanceling canceled: Bool) {
        navigationViewController.dismiss(animated: true)
    }
    func navigationViewController(_ navigationViewController: NavigationViewController, didArriveAt waypoint: Waypoint) -> Bool { true }
    func navigationViewController(_ navigationViewController: NavigationViewController, didUpdate progress: RouteProgress, with location: CLLocation, rawLocation: CLLocation) {}
    func navigationViewController(_ navigationViewController: NavigationViewController, didApproach roadClosure: UpcomingRoadClosure) {}
    func navigationViewController(_ navigationViewController: NavigationViewController, willRerouteFrom location: CLLocation?) {}
    func navigationViewController(_ navigationViewController: NavigationViewController, didRerouteAlong route: Route) {}
    func navigationViewController(_ navigationViewController: NavigationViewController, didFailToRerouteWith error: Error) {}
}

/// Full-screen turn-by-turn navigation, like MapboxNavigation's `NavigationViewController`: instruction banner,
/// map with route line and follow camera, voice, ETA card, end / mute / overview / recenter buttons.
///
///     let vc = NavigationViewController(for: response, routeIndex: 0, routeOptions: options)
///     vc.delegate = self
///     present(vc, animated: true)
open class NavigationViewController: UIViewController {
    public weak var delegate: NavigationViewControllerDelegate?
    public let navigationService: NavigationService
    public private(set) var navigationMapView: NavigationMapView!
    public private(set) var voiceController: RouteVoiceController!
    public var route: Route { navigationService.route }

    /// Show the end-navigation button.
    public var showsCancelButton = true { didSet { if isViewLoaded { cancelButton.isHidden = !showsCancelButton } } }
    /// Offer a way round in the road closure warning. Off by default, for apps whose routes must be driven as planned.
    public var showsDetourButton = false { didSet { if isViewLoaded { detourButton.isHidden = !showsDetourButton } } }
    /// Show the speed limit, where it is known. Off by default: limits come from map data, which can be out of date.
    public var showsSpeedLimits = false { didSet { if isViewLoaded { updateSpeedLimit(navigationService.routeProgress) } } }
    /// Mute voice guidance (same as `NavigationSettings.shared.voiceMuted`, and keeps the mute button in step).
    public var isMuted: Bool {
        get { NavigationSettings.shared.voiceMuted }
        set {
            NavigationSettings.shared.voiceMuted = newValue
            if newValue { voiceController?.stopSpeaking() }
            if isViewLoaded { updateMuteButton() }
        }
    }
    /// Accepted for compatibility; Mapstrix does not collect feedback.
    public var showsEndOfRouteFeedback = false
    public var showsReportFeedback = false

    private let options: NavigationOptions
    private let banner = UIView()
    private let maneuverView = ManeuverView()
    private let distanceLabel = UILabel()
    private let primaryLabel = UILabel()
    private let secondaryLabel = UILabel()
    private let card = UIView()
    private let etaLabel = UILabel()
    private let tripLabel = UILabel()
    private let statusLabel = PaddedLabel()
    private let closureBar = UIStackView()
    private let closureLabel = UILabel()
    private let detourButton = UIButton(type: .system)
    private let speedLimitSign = SpeedLimitSign()
    private let cancelButton = UIButton(type: .system)
    private let muteButton = UIButton(type: .system)
    private let overviewButton = UIButton(type: .system)
    private let recenterButton = UIButton(type: .system)
    private var started = false
    private var arrivedAtFinal = false

    public init(for routeResponse: RouteResponse, routeIndex: Int = 0, routeOptions: RouteOptions, navigationOptions: NavigationOptions? = nil) {
        options = navigationOptions ?? NavigationOptions()
        navigationService = options.navigationService
            ?? MapstrixNavigationService(routeResponse: routeResponse, routeIndex: routeIndex, routeOptions: routeOptions, simulating: options.simulationMode)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    public required init?(coder: NSCoder) { fatalError("use init(for:routeIndex:routeOptions:navigationOptions:)") }

    private var idleTimerWasDisabled: Bool?

    deinit { navigationService.stop() }

    open override func viewDidLoad() {
        super.viewDidLoad()
        let dark = traitCollection.userInterfaceStyle == .dark
        navigationMapView = NavigationMapView(frame: view.bounds, styleURI: options.styleURI ?? (dark ? .navigationNight : .navigationDay))
        navigationMapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigationMapView)
        voiceController = RouteVoiceController(navigationService: navigationService)
        buildUI(dark: dark)
        navigationMapView.onCameraStateChange = { [weak self] state in
            guard let self else { return }
            self.recenterButton.isHidden = !self.started || state == .following
        }
        navigationService.delegate = self
        // The driver ended the trip on the car screen.
        NotificationCenter.default.addObserver(self, selector: #selector(carPlayDidEndNavigation), name: .carPlayDidEndNavigation, object: navigationService)
        navigationMapView.show([navigationService.route])
        updateTrip(navigationService.routeProgress)
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        navigationMapView.followUser()
        navigationService.start()
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Keep the screen on while guiding, like a sat nav. Restored when the controller goes away.
        if idleTimerWasDisabled == nil { idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let was = idleTimerWasDisabled { UIApplication.shared.isIdleTimerDisabled = was }
        idleTimerWasDisabled = nil
    }

    open override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = banner.frame.maxY + 8
        let bottom = view.bounds.height - card.frame.minY + 8
        navigationMapView.viewportPadding = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        // Keep the map data credit visible above the card (its licence requires it).
        let map = navigationMapView.mapView.mapLibreView
        map.attributionButtonPosition = .bottomLeft
        map.attributionButtonMargins = CGPoint(x: 16, y: bottom - view.safeAreaInsets.bottom)
    }

    /// Stop guidance (called automatically when the controller goes away).
    public func endNavigation(canceled: Bool) {
        navigationService.stop()
        voiceController.stopSpeaking()
        delegate?.navigationViewControllerDidDismiss(self, byCanceling: canceled)
    }

    @objc private func carPlayDidEndNavigation() { endNavigation(canceled: true) }

    // MARK: UI

    private func buildUI(dark: Bool) {
        let bannerColor = UIColor(red: 0.220, green: 0.137, blue: 0.612, alpha: 1)
        let cardColor = dark ? UIColor(red: 0.12, green: 0.14, blue: 0.15, alpha: 1) : .white
        let textColor = dark ? UIColor.white : UIColor(red: 0.105, green: 0.122, blue: 0.137, alpha: 1)
        let mutedColor = dark ? UIColor(red: 0.67, green: 0.70, blue: 0.72, alpha: 1) : UIColor(red: 0.36, green: 0.40, blue: 0.44, alpha: 1)

        banner.backgroundColor = bannerColor
        banner.layer.cornerRadius = 18
        banner.layer.shadowColor = UIColor.black.cgColor
        banner.layer.shadowOpacity = 0.25
        banner.layer.shadowRadius = 8
        distanceLabel.font = .systemFont(ofSize: 26, weight: .bold)
        distanceLabel.textColor = .white
        distanceLabel.textAlignment = .center
        distanceLabel.adjustsFontSizeToFitWidth = true
        distanceLabel.minimumScaleFactor = 0.6
        primaryLabel.font = .systemFont(ofSize: 24, weight: .bold)
        primaryLabel.textColor = .white
        primaryLabel.numberOfLines = 2
        primaryLabel.adjustsFontSizeToFitWidth = true
        primaryLabel.minimumScaleFactor = 0.7
        secondaryLabel.font = .systemFont(ofSize: 17)
        secondaryLabel.textColor = UIColor(red: 0.89, green: 0.87, blue: 1.00, alpha: 1)
        secondaryLabel.numberOfLines = 1

        let iconColumn = UIStackView(arrangedSubviews: [maneuverView, distanceLabel])
        iconColumn.axis = .vertical
        iconColumn.alignment = .center
        iconColumn.spacing = 2
        let texts = UIStackView(arrangedSubviews: [primaryLabel, secondaryLabel])
        texts.axis = .vertical
        texts.spacing = 2
        let row = UIStackView(arrangedSubviews: [iconColumn, texts])
        row.spacing = 16
        row.alignment = .center
        banner.addSubview(row)

        card.backgroundColor = cardColor
        card.layer.cornerRadius = 18
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.2
        card.layer.shadowRadius = 8
        etaLabel.font = .systemFont(ofSize: 24, weight: .bold)
        etaLabel.textColor = textColor
        tripLabel.font = .systemFont(ofSize: 16)
        tripLabel.textColor = mutedColor
        let tripTexts = UIStackView(arrangedSubviews: [etaLabel, tripLabel])
        tripTexts.axis = .vertical
        style(cancelButton, symbol: "xmark", label: "End navigation", tint: textColor, background: dark ? UIColor(white: 0.22, alpha: 1) : UIColor(white: 0.94, alpha: 1))
        cancelButton.isHidden = !showsCancelButton
        cancelButton.addAction(UIAction { [weak self] _ in self?.endNavigation(canceled: true) }, for: .touchUpInside)
        let cardRow = UIStackView(arrangedSubviews: [tripTexts, cancelButton])
        cardRow.alignment = .center
        card.addSubview(cardRow)

        for (b, symbol, label) in [(muteButton, "speaker.wave.2.fill", "Mute"), (overviewButton, "arrow.up.left.and.arrow.down.right", "Route overview"),
                                   (recenterButton, "location.north.line.fill", "Recenter")] {
            style(b, symbol: symbol, label: label, tint: textColor, background: cardColor)
        }
        updateMuteButton()
        muteButton.addAction(UIAction { [weak self] _ in
            NavigationSettings.shared.voiceMuted.toggle()
            if NavigationSettings.shared.voiceMuted { self?.voiceController.stopSpeaking() }
            self?.updateMuteButton()
        }, for: .touchUpInside)
        overviewButton.addAction(UIAction { [weak self] _ in self?.navigationMapView.showOverview() }, for: .touchUpInside)
        recenterButton.addAction(UIAction { [weak self] _ in self?.navigationMapView.followUser() }, for: .touchUpInside)
        recenterButton.isHidden = true
        let side = UIStackView(arrangedSubviews: [recenterButton, muteButton, overviewButton])
        side.axis = .vertical
        side.spacing = 12

        statusLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        statusLabel.textColor = .white
        statusLabel.backgroundColor = UIColor(red: 0.75, green: 0.22, blue: 0.17, alpha: 0.95)
        statusLabel.layer.cornerRadius = 12
        statusLabel.clipsToBounds = true
        statusLabel.isHidden = true

        closureLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        closureLabel.textColor = Self.closureText
        closureLabel.adjustsFontSizeToFitWidth = true
        closureLabel.minimumScaleFactor = 0.7
        var detour = UIButton.Configuration.filled()
        detour.title = "Detour"
        detour.baseBackgroundColor = Self.closureText
        detour.baseForegroundColor = .white
        detourButton.configuration = detour
        detourButton.accessibilityLabel = "Find a way round the closed road"
        detourButton.isHidden = !showsDetourButton
        detourButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        detourButton.setContentHuggingPriority(.required, for: .horizontal)
        detourButton.addAction(UIAction { [weak self] _ in self?.findDetour() }, for: .touchUpInside)
        closureBar.addArrangedSubview(closureLabel)
        closureBar.addArrangedSubview(detourButton)
        closureBar.alignment = .center
        closureBar.spacing = 12
        closureBar.isLayoutMarginsRelativeArrangement = true
        closureBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 12)
        closureBar.backgroundColor = UIColor(red: 1.00, green: 0.76, blue: 0.20, alpha: 1)
        closureBar.layer.cornerRadius = 14
        closureBar.isHidden = true
        let notices = UIStackView(arrangedSubviews: [closureBar, statusLabel])
        notices.axis = .vertical
        notices.alignment = .center
        notices.spacing = 8

        for v in [banner, card, side, notices, speedLimitSign] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        for v in [row, cardRow] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            banner.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            banner.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: banner.topAnchor, constant: 16),
            row.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -16),
            row.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -16),
            maneuverView.widthAnchor.constraint(equalToConstant: 56),
            maneuverView.heightAnchor.constraint(equalToConstant: 56),
            iconColumn.widthAnchor.constraint(equalToConstant: 84),

            card.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            card.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            card.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            cardRow.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            cardRow.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            cardRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            cardRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            side.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16),
            side.bottomAnchor.constraint(equalTo: card.topAnchor, constant: -16),

            // Above the map data credit.
            speedLimitSign.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 16),
            speedLimitSign.bottomAnchor.constraint(equalTo: card.topAnchor, constant: -44),

            notices.topAnchor.constraint(equalTo: banner.bottomAnchor, constant: 10),
            notices.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            notices.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
        ])
        primaryLabel.text = "Starting…"
    }

    private func style(_ b: UIButton, symbol: String, label: String, tint: UIColor, background: UIColor) {
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)), for: .normal)
        b.tintColor = tint
        b.backgroundColor = background
        b.layer.cornerRadius = 26
        b.layer.shadowColor = UIColor.black.cgColor
        b.layer.shadowOpacity = 0.2
        b.layer.shadowRadius = 4
        b.layer.shadowOffset = CGSize(width: 0, height: 1)
        b.accessibilityLabel = label
        b.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([b.widthAnchor.constraint(equalToConstant: 52), b.heightAnchor.constraint(equalToConstant: 52)])
    }

    private func updateMuteButton() {
        let muted = NavigationSettings.shared.voiceMuted
        muteButton.setImage(UIImage(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)), for: .normal)
        muteButton.accessibilityLabel = muted ? "Unmute" : "Mute"
    }

    private func setStatus(_ text: String?) {
        statusLabel.text = text
        statusLabel.isHidden = text == nil
    }

    private func updateBanner(_ banner: VisualInstructionBanner?, progress: RouteProgress) {
        if let banner {
            maneuverView.drivingSide = banner.drivingSide.rawValue
            maneuverView.visualInstruction = banner.primaryInstruction
            primaryLabel.text = banner.primaryInstruction.text
            secondaryLabel.text = banner.secondaryInstruction?.text
            secondaryLabel.isHidden = banner.secondaryInstruction == nil
        }
        distanceLabel.text = DistanceFormatter.string(progress.currentLegProgress.currentStepProgress.distanceRemaining)
    }

    private static let closureText = UIColor(red: 0.20, green: 0.13, blue: 0, alpha: 1)

    private func updateClosure(_ closure: UpcomingRoadClosure?) {
        closureBar.isHidden = closure == nil
        guard let closure else { return }
        closureLabel.text = closure.distance > 0 ? "⚠︎ Road reported closed in \(DistanceFormatter.string(closure.distance))" : "⚠︎ Road reported closed here"
    }

    private func updateSpeedLimit(_ progress: RouteProgress) {
        speedLimitSign.limit = showsSpeedLimits ? progress.currentLegProgress.currentSpeedLimit : nil
    }

    private func findDetour() {
        guard let service = navigationService as? MapstrixNavigationService else { return }
        detourButton.isEnabled = false
        setStatus("Finding a way round…")
        service.requestDetour { [weak self] found in
            guard let self else { return }
            self.detourButton.isEnabled = true
            guard !found else { return } // didRerouteAlong has cleared the message.
            let text = "No way round found"
            self.setStatus(text)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.statusLabel.text == text { self?.setStatus(nil) } }
        }
    }

    private func updateTrip(_ p: RouteProgress) {
        let eta = Date().addingTimeInterval(p.durationRemaining)
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        etaLabel.text = f.string(from: eta)
        tripLabel.text = "\(DistanceFormatter.duration(p.durationRemaining)) · \(DistanceFormatter.string(p.distanceRemaining))"
    }
}

extension NavigationViewController: NavigationServiceDelegate {
    public func navigationService(_ service: NavigationService, didUpdate progress: RouteProgress, with location: CLLocation, rawLocation: CLLocation) {
        navigationMapView.update(location: location, progress: progress)
        updateBanner(progress.currentLegProgress.currentStepProgress.currentVisualInstruction, progress: progress)
        updateClosure(progress.upcomingRoadClosure)
        updateSpeedLimit(progress)
        if !arrivedAtFinal { updateTrip(progress) }
        delegate?.navigationViewController(self, didUpdate: progress, with: location, rawLocation: rawLocation)
    }

    public func navigationService(_ service: NavigationService, didApproach roadClosure: UpcomingRoadClosure, routeProgress: RouteProgress) {
        delegate?.navigationViewController(self, didApproach: roadClosure)
    }

    public func navigationService(_ service: NavigationService, didArriveAt waypoint: Waypoint) -> Bool {
        let isFinal = service.routeProgress.isFinalLeg && service.routeProgress.routeIsComplete
        if isFinal {
            arrivedAtFinal = true
            primaryLabel.text = waypoint.name.map { "Arrived at \($0)" } ?? "You have arrived"
            secondaryLabel.isHidden = true
            distanceLabel.text = nil
            maneuverView.set(type: "arrive", modifier: nil)
            etaLabel.text = "Arrived"
            tripLabel.text = waypoint.name
        }
        return delegate?.navigationViewController(self, didArriveAt: waypoint) ?? true
    }

    public func navigationService(_ service: NavigationService, didChangeOffRoute isOffRoute: Bool) {
        setStatus(isOffRoute ? "Off route" : nil)
    }

    public func navigationService(_ service: NavigationService, willRerouteFrom location: CLLocation) {
        setStatus("Finding a new route…")
        delegate?.navigationViewController(self, willRerouteFrom: location)
    }

    public func navigationService(_ service: NavigationService, didRerouteAlong route: Route, at location: CLLocation?, proactive: Bool) {
        setStatus(nil)
        navigationMapView.show([route])
        delegate?.navigationViewController(self, didRerouteAlong: route)
    }

    public func navigationService(_ service: NavigationService, didFailToRerouteWith error: Error) {
        setStatus("Can't find a new route")
        delegate?.navigationViewController(self, didFailToRerouteWith: error)
    }
}

extension Notification.Name {
    /// The driver ended the trip on the car screen. The object is the service.
    static let carPlayDidEndNavigation = Notification.Name("MapstrixCarPlayDidEndNavigation")
}

final class PaddedLabel: UILabel {
    var inset = CGSize(width: 14, height: 8)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: inset.width, dy: inset.height)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + inset.width * 2, height: s.height + inset.height * 2)
    }
}
#endif
