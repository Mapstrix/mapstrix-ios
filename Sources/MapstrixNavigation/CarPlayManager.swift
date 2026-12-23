#if canImport(CarPlay) && canImport(MapLibre)
import CarPlay
import MapKit
import MapstrixCoreNavigation
import MapstrixMaps
import UIKit

/// What the car screen is showing, like MapboxNavigation's `CarPlayActivity`.
public enum CarPlayActivity { case browsing, previewing, navigating }

/// Receives events from `CarPlayManager`, like MapboxNavigation's `CarPlayManagerDelegate`. Every method has a default.
/// Called on the main queue.
public protocol CarPlayManagerDelegate: AnyObject {
    /// Guidance started on the car screen. If the driver started it there, present a `NavigationViewController` with this
    /// service (`NavigationOptions.navigationService`) to show the same trip on the phone.
    func carPlayManager(_ carPlayManager: CarPlayManager, didBeginNavigationWith service: NavigationService)
    /// The trip ended, on either screen.
    func carPlayManagerDidEndNavigation(_ carPlayManager: CarPlayManager)
    /// Buttons for the top bar. Return nil to keep the default ones (Mute and End while navigating).
    func carPlayManager(_ carPlayManager: CarPlayManager, leadingNavigationBarButtonsFor activity: CarPlayActivity) -> [CPBarButton]?
    func carPlayManager(_ carPlayManager: CarPlayManager, trailingNavigationBarButtonsFor activity: CarPlayActivity) -> [CPBarButton]?
}

public extension CarPlayManagerDelegate {
    func carPlayManager(_ carPlayManager: CarPlayManager, didBeginNavigationWith service: NavigationService) {}
    func carPlayManagerDidEndNavigation(_ carPlayManager: CarPlayManager) {}
    func carPlayManager(_ carPlayManager: CarPlayManager, leadingNavigationBarButtonsFor activity: CarPlayActivity) -> [CPBarButton]? { nil }
    func carPlayManager(_ carPlayManager: CarPlayManager, trailingNavigationBarButtonsFor activity: CarPlayActivity) -> [CPBarButton]? { nil }
}

/// The CarPlay scene delegate. Name it in Info.plist and CarPlay works with no more code: see the docs.
@objc(MapstrixCarPlaySceneDelegate)
open class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    open func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController, to window: CPWindow) {
        CarPlayManager.shared.templateApplicationScene(scene, didConnectCarInterfaceController: interfaceController, to: window)
    }

    open func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnect interfaceController: CPInterfaceController, from window: CPWindow) {
        CarPlayManager.shared.templateApplicationScene(scene, didDisconnectCarInterfaceController: interfaceController, from: window)
    }
}

/// Runs the car screen, like MapboxNavigation's `CarPlayManager`: a map while browsing, route previews, and guidance
/// that shares its trip with the phone. A driving trip started on the phone appears in the car by itself, and ending it on
/// either screen ends both. Use it from the main queue.
public final class CarPlayManager: NSObject {
    /// The manager `CarPlaySceneDelegate` uses.
    public static let shared = CarPlayManager()

    public weak var delegate: CarPlayManagerDelegate?
    /// Show driving trips started on the phone in the car.
    public var mirrorsPhoneNavigation = true
    /// Drive trips started on the car screen with simulated locations.
    public var simulatesLocations = false
    public private(set) var activity: CarPlayActivity = .browsing
    public private(set) var interfaceController: CPInterfaceController?
    public private(set) var mapViewController: CarPlayMapViewController?
    public var isConnected: Bool { interfaceController != nil }
    /// The service guiding on the car screen.
    public var navigationService: NavigationService? { trip?.service }

    private let directions: Directions?
    private var mapTemplate: CPMapTemplate?
    private var trip: CarPlayTrip?
    /// Kept here because CPMapTemplate's own getters wait for the car to answer, for seconds if it doesn't.
    private var isPanning = false
    private var previews: [ObjectIdentifier: (response: RouteResponse, options: RouteOptions)] = [:]
    private var previewRequest: URLSessionDataTask?
    /// The trip being looked up after a tap in the route list.
    private var startRequest: URLSessionDataTask?

    public init(directions: Directions? = nil) {
        self.directions = directions
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(serviceDidStart(_:)), name: .navigationServiceDidStart, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(carRoutesDidChange), name: CarRoutes.didChange, object: nil)
    }

    // MARK: Scene

    /// Call from your `CPTemplateApplicationSceneDelegate`, unless you use `CarPlaySceneDelegate`.
    public func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnectCarInterfaceController interfaceController: CPInterfaceController, to window: CPWindow) {
        let map = CarPlayMapViewController()
        let template = CPMapTemplate()
        template.mapDelegate = self
        template.hidesButtonsWithNavigationBar = false
        template.guidanceBackgroundColor = UIColor(red: 0.220, green: 0.137, blue: 0.612, alpha: 1)
        self.interfaceController = interfaceController
        mapTemplate = template
        mapViewController = map
        map.onControlsChange = { [weak self] in self?.updateMapButtons() }
        window.rootViewController = map
        interfaceController.setRootTemplate(template, animated: false, completion: nil)
        updateButtons()
        if mirrorsPhoneNavigation, let running = MapstrixNavigationService.active, running.isDriving { begin(running) }
    }

    public func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectCarInterfaceController interfaceController: CPInterfaceController, from window: CPWindow) {
        previewRequest?.cancel()
        startRequest?.cancel()
        previews = [:]
        let ended = trip
        trip = nil
        ended?.close()
        // The phone carries on with its trip. One that only the car was showing has nobody left to follow it.
        if let ended, ended.service.delegate == nil { ended.service.stop() }
        window.rootViewController = nil
        mapViewController = nil
        mapTemplate = nil
        self.interfaceController = nil
        isPanning = false
        activity = .browsing
    }

    // MARK: Previews

    /// Request routes and let the driver choose one on the car screen.
    public func previewRoutes(for options: RouteOptions, completionHandler: @escaping (Error?) -> Void = { _ in }) {
        previewRequest?.cancel()
        previewRequest = (directions ?? .shared).calculate(options) { [weak self] _, result in
            guard let self else { return }
            switch result {
            case .failure(let error): completionHandler(error)
            case .success(let response):
                self.previewRoutes(for: response, options: options)
                completionHandler(nil)
            }
        }
    }

    /// Let the driver choose between routes you already have.
    public func previewRoutes(for response: RouteResponse, options: RouteOptions) {
        guard let mapTemplate, trip == nil, let routes = response.routes, !routes.isEmpty else { return }
        let choices = routes.enumerated().map { index, route -> CPRouteChoice in
            let time = DistanceFormatter.duration(route.expectedTravelTime)
            let via = route.legs.first?.name ?? ""
            let choice = CPRouteChoice(summaryVariants: [via.isEmpty ? time : "\(time) via \(via)", time], additionalInformationVariants: [DistanceFormatter.string(route.distance)], selectionSummaryVariants: [time])
            choice.userInfo = index
            return choice
        }
        let preview = CPTrip(options: options, choices: choices)
        previews = [ObjectIdentifier(preview): (response, options)]
        activity = .previewing
        mapViewController?.show(routes)
        mapTemplate.showTripPreviews([preview], textConfiguration: CPTripPreviewTextConfiguration(startButtonTitle: "Go", additionalRoutesButtonTitle: "More routes", overviewButtonTitle: "Overview"))
        mapTemplate.updateEstimates(CPTravelEstimates(distance: routes[0].distance, time: routes[0].expectedTravelTime), for: preview)
        updateButtons()
    }

    /// Close the route preview and go back to the map.
    public func cancelRoutesPreview() {
        guard activity == .previewing else { return }
        previews = [:]
        mapTemplate?.hideTripPreviews()
        activity = .browsing
        mapViewController?.browse()
        updateButtons()
    }

    // MARK: The app's routes

    @objc private func carRoutesDidChange() { if activity == .browsing { updateButtons() } }

    private func showRoutes() {
        let items = CarRoutes.all.prefix(Int(CPListTemplate.maximumItemCount)).map { route -> CPListItem in
            let item = CPListItem(text: route.title, detailText: route.subtitle)
            item.handler = { [weak self] _, done in
                // The list shows a spinner until `done`.
                self?.start(route, completion: done)
            }
            return item
        }
        interfaceController?.pushTemplate(CPListTemplate(title: "Routes", sections: [CPListSection(items: Array(items))]), animated: true, completion: nil)
    }

    private func start(_ route: CarRoute, completion: @escaping () -> Void) {
        guard let here = mapViewController?.lastLocation else {
            completion()
            return showProblem("Couldn't find your position. Check that location is allowed on your iPhone.")
        }
        startRequest?.cancel()
        let options = route.routeOptions(from: here.coordinate)
        startRequest = (directions ?? .shared).calculate(options) { [weak self] _, result in
            completion()
            guard let self, self.isConnected, self.trip == nil else { return }
            switch result {
            case .failure: self.showProblem("Couldn't find a route. Try again in a moment.")
            case .success(let response):
                guard response.routes?.isEmpty == false else { return self.showProblem("Couldn't find a route.") }
                self.interfaceController?.popToRootTemplate(animated: true, completion: nil)
                self.beginNavigationWithCarPlay(navigationService: self.service(for: response, index: 0, options: options))
            }
        }
    }

    private func showProblem(_ message: String) {
        let ok = CPAlertAction(title: "OK", style: .default) { [weak self] _ in self?.interfaceController?.dismissTemplate(animated: true, completion: nil) }
        interfaceController?.presentTemplate(CPAlertTemplate(titleVariants: [message], actions: [ok]), animated: true, completion: nil)
    }

    private func service(for response: RouteResponse, index: Int, options: RouteOptions) -> MapstrixNavigationService {
        MapstrixNavigationService(routeResponse: response, routeIndex: index, routeOptions: options, directions: directions, simulating: simulatesLocations ? .always : .never)
    }

    // MARK: Guidance

    /// Show `navigationService`'s trip on the car screen, starting it if needed. Trips from the phone do this by
    /// themselves unless `mirrorsPhoneNavigation` is off.
    public func beginNavigationWithCarPlay(using currentLocation: CLLocationCoordinate2D? = nil, navigationService: NavigationService) {
        guard isConnected else { return }
        begin(navigationService)
        navigationService.start()
    }

    /// End the trip on both screens.
    public func endNavigation() {
        guard let service = trip?.service else { return }
        // The phone's NavigationViewController ends itself (and tells its delegate) on this one.
        NotificationCenter.default.post(name: .carPlayDidEndNavigation, object: service)
        service.stop()
        if trip?.service === service { tripDidEnd() }
    }

    @objc private func serviceDidStart(_ n: Notification) {
        guard mirrorsPhoneNavigation, let service = n.object as? MapstrixNavigationService, service.isDriving else { return }
        begin(service)
    }

    private func begin(_ service: NavigationService) {
        guard let mapTemplate, let mapViewController, trip?.service !== service else { return }
        previewRequest?.cancel()
        startRequest?.cancel()
        // The phone may start a trip while the car shows the route list.
        if let interfaceController, interfaceController.templates.count > 1 { interfaceController.popToRootTemplate(animated: true, completion: nil) }
        if activity == .previewing { mapTemplate.hideTripPreviews(); previews = [:] }
        trip?.close()
        activity = .navigating
        let trip = CarPlayTrip(service: service, template: mapTemplate, map: mapViewController)
        trip.onEnd = { [weak self] in self?.tripDidEnd() }
        trip.onArrivalConfirmed = { [weak self] in self?.arrivalConfirmed() }
        self.trip = trip
        trip.begin()
        updateButtons()
        delegate?.carPlayManager(self, didBeginNavigationWith: service)
    }

    private func arrivalConfirmed() {
        guard let service = trip?.service else { return }
        // A phone showing the trip keeps its "Arrived" screen until the driver closes it there.
        if service.delegate == nil { service.stop() }
        if trip?.service === service { tripDidEnd() }
    }

    private func tripDidEnd() {
        guard let ended = trip else { return }
        trip = nil
        ended.close()
        activity = .browsing
        mapViewController?.browse()
        updateButtons()
        delegate?.carPlayManagerDidEndNavigation(self)
    }

    // MARK: Buttons

    private func updateButtons() {
        guard let mapTemplate else { return }
        var leading: [CPBarButton] = []
        var trailing: [CPBarButton] = []
        switch activity {
        case .browsing:
            if !CarRoutes.all.isEmpty { trailing = [CPBarButton(title: "Routes") { [weak self] _ in self?.showRoutes() }] }
        case .previewing: leading = [CPBarButton(title: "Cancel") { [weak self] _ in self?.cancelRoutesPreview() }]
        case .navigating:
            leading = [CPBarButton(title: NavigationSettings.shared.voiceMuted ? "Unmute" : "Mute") { [weak self] _ in
                NavigationSettings.shared.voiceMuted.toggle()
                self?.updateButtons()
            }]
            trailing = [CPBarButton(title: "End") { [weak self] _ in self?.endNavigation() }]
        }
        mapTemplate.leadingNavigationBarButtons = delegate?.carPlayManager(self, leadingNavigationBarButtonsFor: activity) ?? leading
        mapTemplate.trailingNavigationBarButtons = delegate?.carPlayManager(self, trailingNavigationBarButtonsFor: activity) ?? trailing
        updateMapButtons()
    }

    private func updateMapButtons() {
        guard let mapTemplate, let map = mapViewController else { return }
        func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> CPMapButton {
            let b = CPMapButton { _ in action() }
            b.image = UIImage(systemName: symbol, compatibleWith: map.traitCollection)
            b.image?.accessibilityLabel = label
            return b
        }
        guard !isPanning else {
            mapTemplate.mapButtons = [button("checkmark", "Done") { [weak self] in self?.mapTemplate?.dismissPanningInterface(animated: true) }]
            return
        }
        var buttons: [CPMapButton] = []
        if map.canRecenter { buttons.append(button("location.north.line.fill", "Recenter") { [weak map] in map?.recenter() }) }
        buttons.append(button("arrow.up.and.down.and.arrow.left.and.right", "Move the map") { [weak self] in self?.mapTemplate?.showPanningInterface(animated: true) })
        buttons.append(button("plus.magnifyingglass", "Zoom in") { [weak map] in map?.zoom(by: 1) })
        buttons.append(button("minus.magnifyingglass", "Zoom out") { [weak map] in map?.zoom(by: -1) })
        mapTemplate.mapButtons = buttons
    }
}

extension CarPlayManager: CPMapTemplateDelegate {
    public func mapTemplate(_ mapTemplate: CPMapTemplate, selectedPreviewFor trip: CPTrip, using routeChoice: CPRouteChoice) {
        guard let preview = previews[ObjectIdentifier(trip)], let routes = preview.response.routes, let index = routeChoice.userInfo as? Int, routes.indices.contains(index) else { return }
        mapViewController?.show([routes[index]] + routes.enumerated().filter { $0.offset != index }.map(\.element))
        mapTemplate.updateEstimates(CPTravelEstimates(distance: routes[index].distance, time: routes[index].expectedTravelTime), for: trip)
    }

    public func mapTemplate(_ mapTemplate: CPMapTemplate, startedTrip trip: CPTrip, using routeChoice: CPRouteChoice) {
        guard let preview = previews[ObjectIdentifier(trip)] else { return }
        beginNavigationWithCarPlay(navigationService: service(for: preview.response, index: routeChoice.userInfo as? Int ?? 0, options: preview.options))
    }

    /// CarPlay ended the trip, for example because another navigation app started one.
    public func mapTemplateDidCancelNavigation(_ mapTemplate: CPMapTemplate) { endNavigation() }

    public func mapTemplateDidShowPanningInterface(_ mapTemplate: CPMapTemplate) {
        isPanning = true
        mapViewController?.stopFollowing()
        updateMapButtons()
    }

    public func mapTemplateDidDismissPanningInterface(_ mapTemplate: CPMapTemplate) {
        isPanning = false
        updateMapButtons()
    }

    public func mapTemplate(_ mapTemplate: CPMapTemplate, panWith direction: CPMapTemplate.PanDirection) {
        guard let map = mapViewController else { return }
        let step = min(map.view.bounds.width, map.view.bounds.height) / 3
        map.pan(by: CGPoint(x: direction.contains(.left) ? step : direction.contains(.right) ? -step : 0,
                            y: direction.contains(.up) ? step : direction.contains(.down) ? -step : 0), animated: true)
    }

    public func mapTemplateDidBeginPanGesture(_ mapTemplate: CPMapTemplate) { mapViewController?.beginPan() }
    public func mapTemplate(_ mapTemplate: CPMapTemplate, didUpdatePanGestureWithTranslation translation: CGPoint, velocity: CGPoint) {
        mapViewController?.updatePan(translation: translation)
    }
}

extension MapstrixNavigationService {
    var isDriving: Bool { routeOptions.profileIdentifier.rawValue.contains("driving") }
}

extension CPTravelEstimates {
    convenience init(distance: LocationDistance, time: TimeInterval) {
        self.init(distanceRemaining: DistanceFormatter.measurement(distance), timeRemaining: max(time, 0))
    }
}

extension CPTrip {
    convenience init(options: RouteOptions, choices: [CPRouteChoice]) {
        func item(_ waypoint: Waypoint?, _ fallback: String) -> MKMapItem {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: waypoint?.coordinate ?? CLLocationCoordinate2D()))
            item.name = waypoint?.name ?? fallback
            return item
        }
        self.init(origin: item(options.waypoints.first, "Start"), destination: item(options.waypoints.last, "Destination"), routeChoices: choices)
    }
}
#endif
