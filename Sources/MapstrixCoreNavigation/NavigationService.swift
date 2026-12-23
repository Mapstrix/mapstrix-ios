import Foundation

public enum SimulationMode {
    /// Drive the route with simulated locations (demos, the iOS Simulator).
    case always
    /// Use the device's location.
    case never
}

/// Receives navigation events, like MapboxCoreNavigation's `NavigationServiceDelegate`. Every method has a
/// default, so implement only what you need. Called on the main queue.
public protocol NavigationServiceDelegate: AnyObject {
    func navigationService(_ service: NavigationService, didUpdate progress: RouteProgress, with location: CLLocation, rawLocation: CLLocation)
    func navigationService(_ service: NavigationService, didPassVisualInstructionPoint instruction: VisualInstructionBanner, routeProgress: RouteProgress)
    func navigationService(_ service: NavigationService, didPassSpokenInstructionPoint instruction: SpokenInstruction, routeProgress: RouteProgress)
    /// A known road closure is close ahead on the route. Called once for each.
    func navigationService(_ service: NavigationService, didApproach roadClosure: UpcomingRoadClosure, routeProgress: RouteProgress)
    /// Return false to stay on the finished leg instead of moving to the next one.
    func navigationService(_ service: NavigationService, didArriveAt waypoint: Waypoint) -> Bool
    func navigationService(_ service: NavigationService, shouldRerouteFrom location: CLLocation) -> Bool
    func navigationService(_ service: NavigationService, willRerouteFrom location: CLLocation)
    func navigationService(_ service: NavigationService, didRerouteAlong route: Route, at location: CLLocation?, proactive: Bool)
    func navigationService(_ service: NavigationService, didFailToRerouteWith error: Error)
    func navigationService(_ service: NavigationService, didChangeOffRoute isOffRoute: Bool)
}

public extension NavigationServiceDelegate {
    func navigationService(_ service: NavigationService, didUpdate progress: RouteProgress, with location: CLLocation, rawLocation: CLLocation) {}
    func navigationService(_ service: NavigationService, didPassVisualInstructionPoint instruction: VisualInstructionBanner, routeProgress: RouteProgress) {}
    func navigationService(_ service: NavigationService, didPassSpokenInstructionPoint instruction: SpokenInstruction, routeProgress: RouteProgress) {}
    func navigationService(_ service: NavigationService, didApproach roadClosure: UpcomingRoadClosure, routeProgress: RouteProgress) {}
    func navigationService(_ service: NavigationService, didArriveAt waypoint: Waypoint) -> Bool { true }
    func navigationService(_ service: NavigationService, shouldRerouteFrom location: CLLocation) -> Bool { true }
    func navigationService(_ service: NavigationService, willRerouteFrom location: CLLocation) {}
    func navigationService(_ service: NavigationService, didRerouteAlong route: Route, at location: CLLocation?, proactive: Bool) {}
    func navigationService(_ service: NavigationService, didFailToRerouteWith error: Error) {}
    func navigationService(_ service: NavigationService, didChangeOffRoute isOffRoute: Bool) {}
}

public extension Notification.Name {
    /// userInfo: `.routeProgressKey`, `.locationKey`, `.rawLocationKey`.
    static let routeControllerProgressDidChange = Notification.Name("MapstrixRouteControllerProgressDidChange")
    /// userInfo: `.routeProgressKey`, `.visualInstructionKey`.
    static let routeControllerDidPassVisualInstructionPoint = Notification.Name("MapstrixRouteControllerDidPassVisualInstructionPoint")
    /// userInfo: `.routeProgressKey`, `.spokenInstructionKey`.
    static let routeControllerDidPassSpokenInstructionPoint = Notification.Name("MapstrixRouteControllerDidPassSpokenInstructionPoint")
    /// userInfo: `.routeProgressKey`, `.roadClosureKey`.
    static let routeControllerDidApproachRoadClosure = Notification.Name("MapstrixRouteControllerDidApproachRoadClosure")
    static let routeControllerWillReroute = Notification.Name("MapstrixRouteControllerWillReroute")
    static let routeControllerDidReroute = Notification.Name("MapstrixRouteControllerDidReroute")
    /// A `MapstrixNavigationService` started or stopped guiding. The object is the service.
    static let navigationServiceDidStart = Notification.Name("MapstrixNavigationServiceDidStart")
    static let navigationServiceDidStop = Notification.Name("MapstrixNavigationServiceDidStop")
}

public struct RouteControllerNotificationUserInfoKey: Hashable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let routeProgressKey = Self(rawValue: "progress")
    public static let locationKey = Self(rawValue: "location")
    public static let rawLocationKey = Self(rawValue: "rawLocation")
    public static let visualInstructionKey = Self(rawValue: "visualInstruction")
    public static let spokenInstructionKey = Self(rawValue: "spokenInstruction")
    public static let roadClosureKey = Self(rawValue: "roadClosure")
}

/// Runs a trip: feeds locations to the tracker, reports progress, reroutes. Like Mapbox's `NavigationService`.
public protocol NavigationService: AnyObject {
    var delegate: NavigationServiceDelegate? { get set }
    var route: Route { get }
    var routeOptions: RouteOptions { get }
    var routeProgress: RouteProgress { get }
    var simulationMode: SimulationMode { get }
    func start()
    func stop()
}

/// The Mapstrix navigation service, like `MapboxNavigationService`.
public final class MapstrixNavigationService: NSObject, NavigationService {
    /// The service guiding now, if any. CarPlay uses it to join a trip that started before the car was connected.
    public private(set) static weak var active: MapstrixNavigationService?

    public weak var delegate: NavigationServiceDelegate?
    public private(set) var route: Route
    public private(set) var routeOptions: RouteOptions
    public private(set) var routeProgress: RouteProgress
    public let simulationMode: SimulationMode
    public let directions: Directions
    public var trackerOptions: RouteTrackerOptions
    /// Speed of simulated driving.
    public var simulationSpeedMultiplier: Double = 1 { didSet { if isRunning, simulationMode == .always { restartSimulation() } } }
    /// Reroute automatically when off-route.
    public var isRerouteEnabled = true
    /// Minimum seconds between reroute requests.
    public var rerouteMinimumInterval: TimeInterval = 3

    public private(set) var isRunning = false
    public private(set) var isRerouting = false
    public private(set) var rawLocation: CLLocation?

    private var tracker: RouteTracker
    private var locationSource: LocationSource?
    private var lastRerouteAt: Date?
    private lazy var tripMeter = TripMeter { [weak self] id in
        guard let self else { return }
        TripReporter.report(tripIdentifier: id, credentials: self.directions.credentials)
    }

    public init(routeResponse: RouteResponse, routeIndex: Int = 0, routeOptions: RouteOptions, directions: Directions? = nil,
                simulating: SimulationMode = .never, trackerOptions: RouteTrackerOptions = RouteTrackerOptions()) {
        let route = routeResponse.routes![routeIndex]
        self.route = route
        self.routeOptions = routeOptions
        self.directions = directions ?? Directions.shared
        simulationMode = simulating
        self.trackerOptions = trackerOptions
        tracker = RouteTracker(route: route, routeOptions: routeOptions, options: trackerOptions)
        routeProgress = tracker.initialProgress()
        super.init()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        tripMeter.routeSet(to: routeOptions.waypoints.last?.coordinate)
        Self.active = self
        NotificationCenter.default.post(name: .navigationServiceDidStart, object: self)
        startLocationSource()
    }

    public func stop() {
        let wasRunning = isRunning
        isRunning = false
        tripMeter.stopped()
        locationSource?.stop()
        locationSource = nil
        if Self.active === self { Self.active = nil }
        if wasRunning { NotificationCenter.default.post(name: .navigationServiceDidStop, object: self) }
    }

    /// Replace the route (for example after picking an alternative); keeps running.
    public func updateRoute(_ route: Route, routeOptions: RouteOptions? = nil, legIndex: Int = 0) {
        replaceRoute(route, routeOptions: routeOptions, legIndex: legIndex)
        tripMeter.routeSet(to: self.routeOptions.waypoints.last?.coordinate)
    }

    private func replaceRoute(_ route: Route, routeOptions: RouteOptions?, legIndex: Int) {
        self.route = route
        if let routeOptions { self.routeOptions = routeOptions }
        tracker = RouteTracker(route: route, routeOptions: self.routeOptions, options: trackerOptions, legIndex: legIndex)
        routeProgress = tracker.initialProgress()
        if isRunning, simulationMode == .always { restartSimulation() }
    }

    /// Feed a location directly (tests, custom location providers).
    public func locationManager(didUpdate location: CLLocation) {
        guard isRunning || locationSource == nil else { return }
        handle(location)
    }

    private func startLocationSource() {
        let source: LocationSource = simulationMode == .always
            ? SimulatedLocationSource(route: route, speedMultiplier: simulationSpeedMultiplier)
            : DeviceLocationSource()
        source.onLocation = { [weak self] in self?.handle($0) }
        locationSource = source
        source.start()
    }

    private func restartSimulation() {
        locationSource?.stop()
        startLocationSource()
    }

    private func handle(_ location: CLLocation) {
        rawLocation = location
        if isRunning, simulationMode != .always { tripMeter.guiding() }
        let u = tracker.update(location)
        routeProgress = u.routeProgress

        if u.offRouteChanged { delegate?.navigationService(self, didChangeOffRoute: u.isOffRoute) }
        if let banner = u.newVisualInstruction {
            delegate?.navigationService(self, didPassVisualInstructionPoint: banner, routeProgress: u.routeProgress)
            post(.routeControllerDidPassVisualInstructionPoint, [.routeProgressKey: u.routeProgress, .visualInstructionKey: banner])
        }
        if let voice = u.newSpokenInstruction {
            delegate?.navigationService(self, didPassSpokenInstructionPoint: voice, routeProgress: u.routeProgress)
            post(.routeControllerDidPassSpokenInstructionPoint, [.routeProgressKey: u.routeProgress, .spokenInstructionKey: voice])
        }
        if let closure = u.newRoadClosure {
            delegate?.navigationService(self, didApproach: closure, routeProgress: u.routeProgress)
            post(.routeControllerDidApproachRoadClosure, [.routeProgressKey: u.routeProgress, .roadClosureKey: closure])
        }
        delegate?.navigationService(self, didUpdate: u.routeProgress, with: u.location, rawLocation: location)
        post(.routeControllerProgressDidChange, [.routeProgressKey: u.routeProgress, .locationKey: u.location, .rawLocationKey: location])

        if let leg = u.arrivedAtWaypointLegIndex, let waypoint = route.legs[leg].destination ?? fallbackWaypoint(afterLeg: leg) {
            let advance = delegate?.navigationService(self, didArriveAt: waypoint) ?? true
            if !advance { tracker.navigateToLeg(leg) }
        }
        if u.arrivedAtFinalDestination, let waypoint = route.legs.last?.destination ?? fallbackWaypoint(afterLeg: route.legs.count - 1) {
            tripMeter.finished()
            _ = delegate?.navigationService(self, didArriveAt: waypoint)
            if simulationMode == .always { locationSource?.stop() }
        }
        if u.isOffRoute { reroute(from: u.location) }
    }

    private func fallbackWaypoint(afterLeg leg: Int) -> Waypoint? {
        let stops = routeOptions.legSeparators
        return stops.indices.contains(leg + 1) ? stops[leg + 1] : nil
    }

    private func reroute(from location: CLLocation) {
        guard isRerouteEnabled, !isRerouting, simulationMode != .always else { return }
        if let last = lastRerouteAt, Date().timeIntervalSince(last) < rerouteMinimumInterval { return }
        guard delegate?.navigationService(self, shouldRerouteFrom: location) ?? true,
              let options = routeProgress.reroutingOptions(from: location) else { return }
        isRerouting = true
        lastRerouteAt = Date()
        delegate?.navigationService(self, willRerouteFrom: location)
        post(.routeControllerWillReroute, [.locationKey: location])
        options.includesAlternativeRoutes = false
        options.tripIdentifier = tripMeter.tripIdentifier
        directions.calculate(options) { [weak self] _, result in
            guard let self else { return }
            self.isRerouting = false
            guard self.isRunning else { return }
            switch result {
            case .success(let response):
                guard let route = response.routes?.first else { return }
                self.replaceRoute(route, routeOptions: options, legIndex: 0)
                self.delegate?.navigationService(self, didRerouteAlong: route, at: location, proactive: false)
                self.post(.routeControllerDidReroute, [.locationKey: location])
            case .failure(let error):
                self.delegate?.navigationService(self, didFailToRerouteWith: error)
            }
        }
    }

    /// Look for a way round the known road closures ahead, and take it if it meets fewer of them. Later reroutes avoid closures too.
    /// `completion` gets false when there is no better way: the route stays as it is. Called on the main queue.
    public func requestDetour(completion: ((Bool) -> Void)? = nil) {
        guard isRunning, !isRerouting, tracker.closuresLeft > 0, let location = rawLocation,
              let options = routeProgress.reroutingOptions(from: location) else { completion?(false); return }
        isRerouting = true
        options.includesAlternativeRoutes = false
        options.avoidsRoadClosures = true
        options.tripIdentifier = tripMeter.tripIdentifier
        let requestedFor = route
        directions.calculate(options) { [weak self] _, result in
            guard let self else { return }
            self.isRerouting = false
            guard self.isRunning, self.route === requestedFor, case .success(let response) = result, let route = response.routes?.first,
                  route.legs.reduce(0, { $0 + ($1.incidents ?? []).filter { $0.roadIsClosed == true }.count }) < self.tracker.closuresLeft
            else { completion?(false); return }
            self.replaceRoute(route, routeOptions: options, legIndex: 0)
            self.delegate?.navigationService(self, didRerouteAlong: route, at: location, proactive: true)
            self.post(.routeControllerDidReroute, [.locationKey: location])
            completion?(true)
        }
    }

    private func post(_ name: Notification.Name, _ info: [RouteControllerNotificationUserInfoKey: Any]) {
        NotificationCenter.default.post(name: name, object: self, userInfo: info)
    }
}

// MARK: - Location sources

protocol LocationSource: AnyObject {
    var onLocation: ((CLLocation) -> Void)? { get set }
    func start()
    func stop()
}

/// Device GPS through CLLocationManager, tuned for driving. Keeps running in the background when the app
/// declares the `location` background mode (UIBackgroundModes); "When In Use" permission is enough, because
/// updates start while the app is in the foreground. iOS shows the blue location indicator meanwhile.
final class DeviceLocationSource: NSObject, LocationSource, CLLocationManagerDelegate {
    var onLocation: ((CLLocation) -> Void)?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        #if os(iOS)
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        #endif
    }

    func start() {
        #if os(iOS)
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        if Self.hasLocationBackgroundMode {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }
        #endif
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        #if os(iOS)
        if Self.hasLocationBackgroundMode { manager.allowsBackgroundLocationUpdates = false }
        #endif
    }

    /// Setting allowsBackgroundLocationUpdates without the background mode raises an exception.
    static var hasLocationBackgroundMode: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("location") ?? false
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations where l.horizontalAccuracy >= 0 { onLocation?(l) }
    }
}

/// Replays `RouteSimulator` fixes once a second.
final class SimulatedLocationSource: LocationSource {
    var onLocation: ((CLLocation) -> Void)?
    private let fixes: [CLLocation]
    private var index = 0
    private var timer: Timer?

    init(route: Route, speedMultiplier: Double) {
        fixes = RouteSimulator(route: route, speedMultiplier: speedMultiplier, startDate: Date()).locations()
    }

    func start() {
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        guard index < fixes.count else { stop(); return }
        let f = fixes[index]
        index += 1
        // Stamp with the real time so consumers see live fixes.
        onLocation?(CLLocation(coordinate: f.coordinate, altitude: f.altitude, horizontalAccuracy: f.horizontalAccuracy,
                               verticalAccuracy: f.verticalAccuracy, course: f.course, speed: f.speed, timestamp: Date()))
    }
}
