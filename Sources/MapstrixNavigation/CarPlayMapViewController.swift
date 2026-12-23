#if canImport(CarPlay) && canImport(MapLibre)
import MapstrixCoreNavigation
import MapstrixMaps
import UIKit

/// The map behind CarPlay's own controls, day or night as the car asks. Used for browsing and guidance alike.
public final class CarPlayMapViewController: UIViewController, CLLocationManagerDelegate {
    public private(set) var navigationMapView: NavigationMapView!
    var onControlsChange: (() -> Void)?
    /// The driver has moved the map away from their position.
    var canRecenter: Bool { isViewLoaded && navigationMapView.cameraState == .idle }

    private let credit = PaddedLabel()
    private let locationManager = CLLocationManager()
    private var isBrowsing = true
    /// The driver's last known position, while browsing.
    private(set) var lastLocation: CLLocation?
    private var panned = CGPoint.zero

    private var styleURI: StyleURI { traitCollection.userInterfaceStyle == .dark ? .navigationNight : .navigationDay }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationMapView = NavigationMapView(frame: view.bounds, styleURI: styleURI)
        navigationMapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigationMapView)
        navigationMapView.onCameraStateChange = { [weak self] _ in self?.onControlsChange?() }

        // Nobody can tap an "i" button on a car screen, so the data credit is written out.
        navigationMapView.mapView.mapLibreView.attributionButton.isHidden = true
        credit.text = "© OpenStreetMap contributors"
        credit.font = .systemFont(ofSize: 9)
        credit.textColor = .label
        credit.backgroundColor = .systemBackground.withAlphaComponent(0.6)
        credit.inset = CGSize(width: 4, height: 1)
        credit.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(credit)
        NSLayoutConstraint.activate([
            credit.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            credit.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        locationManager.delegate = self
        browse()
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        // CarPlay's safe area leaves out its guidance panel and buttons.
        navigationMapView.viewportPadding = view.safeAreaInsets
    }

    public override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if isViewLoaded, traitCollection.userInterfaceStyle != previous?.userInterfaceStyle { navigationMapView.setStyle(styleURI) }
    }

    // MARK: What to show

    /// The map around the driver. Never asks for permission: that has to happen on the phone.
    func browse() {
        isBrowsing = true
        navigationMapView.removeRoutes()
        navigationMapView.followUser()
        startLocating()
    }

    func show(_ routes: [Route]) {
        isBrowsing = false
        navigationMapView.show(routes)
        navigationMapView.showOverview()
    }

    func navigate(_ route: Route) {
        isBrowsing = false
        locationManager.stopUpdatingLocation()
        let moved = canRecenter
        navigationMapView.show([route])
        if !moved || navigationMapView.cameraState == .overview { navigationMapView.followUser() }
    }

    func update(location: CLLocation, progress: RouteProgress) { navigationMapView.update(location: location, progress: progress) }

    // MARK: Moving the map

    func recenter() { navigationMapView.followUser() }
    func stopFollowing() { navigationMapView.stopFollowing() }

    func zoom(by levels: Double) {
        stopFollowing()
        let map = navigationMapView.mapView.mapLibreView
        map.setZoomLevel(map.zoomLevel + levels, animated: true)
    }

    func beginPan() { panned = .zero; stopFollowing() }

    /// `translation` counts from the start of the gesture.
    func updatePan(translation: CGPoint) {
        pan(by: CGPoint(x: translation.x - panned.x, y: translation.y - panned.y), animated: false)
        panned = translation
    }

    func pan(by offset: CGPoint, animated: Bool) {
        stopFollowing()
        let map = navigationMapView.mapView.mapLibreView
        let center = map.convert(map.centerCoordinate, toPointTo: map)
        map.setCenter(map.convert(CGPoint(x: center.x - offset.x, y: center.y - offset.y), toCoordinateFrom: map), animated: animated)
    }

    // MARK: Location while browsing

    private func startLocating() {
        guard [.authorizedWhenInUse, .authorizedAlways].contains(locationManager.authorizationStatus) else { return }
        locationManager.startUpdatingLocation()
    }

    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { if isBrowsing { startLocating() } }

    public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isBrowsing, let last = locations.last, last.horizontalAccuracy >= 0 else { return }
        lastLocation = last
        navigationMapView.update(location: last, progress: nil)
    }
}
#endif
