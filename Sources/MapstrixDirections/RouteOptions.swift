import Foundation

/// A routing profile, like MapboxDirections' `ProfileIdentifier`.
public struct ProfileIdentifier: RawRepresentable, Hashable, Codable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let automobile = ProfileIdentifier(rawValue: "mapbox/driving")
    /// Accepted for compatibility; Mapstrix has no live traffic, so it routes like `automobile`.
    public static let automobileAvoidingTraffic = ProfileIdentifier(rawValue: "mapbox/driving-traffic")
    public static let cycling = ProfileIdentifier(rawValue: "mapbox/cycling")
    public static let walking = ProfileIdentifier(rawValue: "mapbox/walking")
}

public enum RouteShapeFormat: String, Codable {
    case polyline, polyline6, geoJSON = "geojson"
    var precision: Int { self == .polyline ? 5 : 6 }
}

public enum RouteShapeResolution: String, Codable { case none = "false", low = "simplified", full }

public enum MeasurementSystem: String, Codable {
    case metric, imperial

    /// Units used on road signs: miles in the UK, US, Liberia and Myanmar (the UK is otherwise metric, so
    /// `Locale.usesMetricSystem` is not enough).
    public init(roadDistancesIn locale: Locale) {
        let region = locale.regionCode ?? ""
        self = ["GB", "US", "LR", "MM"].contains(region) ? .imperial : .metric
    }
}

/// Road types to avoid (`exclude=`).
public struct RoadClasses: OptionSet, Hashable, Codable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let toll = RoadClasses(rawValue: 1 << 1)
    public static let restricted = RoadClasses(rawValue: 1 << 2)
    public static let motorway = RoadClasses(rawValue: 1 << 3)
    public static let ferry = RoadClasses(rawValue: 1 << 4)
    public static let tunnel = RoadClasses(rawValue: 1 << 5)

    var names: [String] {
        [(RoadClasses.toll, "toll"), (.restricted, "restricted"), (.motorway, "motorway"), (.ferry, "ferry"), (.tunnel, "tunnel")]
            .filter { contains($0.0) }.map { $0.1 }
    }
}

/// Extra data for each piece of a leg's line (`annotations=`), like MapboxDirections' `AttributeOptions`.
public struct AttributeOptions: OptionSet, Hashable, Codable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// Speed limits, in `RouteLeg.segmentMaximumSpeedLimits`. Driving only.
    public static let maximumSpeedLimit = AttributeOptions(rawValue: 1 << 5)
}

/// What to request from the Directions API, like MapboxDirections' `RouteOptions`.
open class RouteOptions: Equatable {
    public var waypoints: [Waypoint]
    public var profileIdentifier: ProfileIdentifier
    public var includesAlternativeRoutes = false
    public var includesSteps = false
    public var shapeFormat: RouteShapeFormat = .polyline6
    public var routeShapeResolution: RouteShapeResolution = .low
    public var includesSpokenInstructions = false
    public var includesVisualInstructions = false
    public var includesExitRoundaboutManeuver = false
    public var allowsUTurnAtWaypoint = false
    public var roadClassesToAvoid: RoadClasses = []
    public var attributeOptions: AttributeOptions = []
    /// Look for a way round known road closures. Off by default: the route stays the same and only lists them in `RouteLeg.incidents`.
    public var avoidsRoadClosures = false
    public var distanceMeasurementSystem: MeasurementSystem
    /// The navigation trip this request reroutes, set by the navigation SDK. Not copied to other requests.
    public var tripIdentifier: String?
    public var locale: Locale {
        didSet { distanceMeasurementSystem = MeasurementSystem(roadDistancesIn: locale) }
    }

    public init(waypoints: [Waypoint], profileIdentifier: ProfileIdentifier? = nil) {
        self.waypoints = waypoints
        self.profileIdentifier = profileIdentifier ?? .automobile
        locale = .current
        distanceMeasurementSystem = MeasurementSystem(roadDistancesIn: .current)
    }

    public convenience init(coordinates: [LocationCoordinate2D], profileIdentifier: ProfileIdentifier? = nil) {
        self.init(waypoints: coordinates.map { Waypoint(coordinate: $0) }, profileIdentifier: profileIdentifier)
    }

    /// Copy with different waypoints (used for reroutes).
    open func copy(with waypoints: [Waypoint]) -> RouteOptions {
        let o = RouteOptions(waypoints: waypoints, profileIdentifier: profileIdentifier)
        o.copySettings(from: self)
        return o
    }

    public func copySettings(from other: RouteOptions) {
        includesAlternativeRoutes = other.includesAlternativeRoutes
        includesSteps = other.includesSteps
        shapeFormat = other.shapeFormat
        routeShapeResolution = other.routeShapeResolution
        includesSpokenInstructions = other.includesSpokenInstructions
        includesVisualInstructions = other.includesVisualInstructions
        includesExitRoundaboutManeuver = other.includesExitRoundaboutManeuver
        allowsUTurnAtWaypoint = other.allowsUTurnAtWaypoint
        roadClassesToAvoid = other.roadClassesToAvoid
        attributeOptions = other.attributeOptions
        avoidsRoadClosures = other.avoidsRoadClosures
        locale = other.locale
        distanceMeasurementSystem = other.distanceMeasurementSystem
    }

    /// `lng,lat;lng,lat;…`
    public var coordinatesPath: String {
        waypoints.map { "\(Self.fmt($0.coordinate.longitude)),\(Self.fmt($0.coordinate.latitude))" }.joined(separator: ";")
    }

    /// `/directions/v5/{profile}/{coordinates}`
    public var path: String { "directions/v5/\(profileIdentifier.rawValue)/\(coordinatesPath)" }

    /// Query parameters without the access token.
    open var urlQueryItems: [URLQueryItem] {
        var q: [URLQueryItem] = []
        func add(_ k: String, _ v: String) { q.append(URLQueryItem(name: k, value: v)) }
        add("alternatives", String(includesAlternativeRoutes))
        add("geometries", shapeFormat.rawValue)
        add("overview", routeShapeResolution.rawValue)
        add("steps", String(includesSteps))
        add("continue_straight", String(!allowsUTurnAtWaypoint))
        if includesExitRoundaboutManeuver { add("roundabout_exits", "true") }
        if includesVisualInstructions { add("banner_instructions", "true") }
        if includesSpokenInstructions {
            add("voice_instructions", "true")
            add("voice_units", distanceMeasurementSystem.rawValue)
        }
        add("language", locale.identifier.replacingOccurrences(of: "_", with: "-"))
        if !roadClassesToAvoid.isEmpty { add("exclude", roadClassesToAvoid.names.joined(separator: ",")) }
        if attributeOptions.contains(.maximumSpeedLimit) { add("annotations", "maxspeed") }
        if avoidsRoadClosures { add("closures", "avoid") }
        if waypoints.contains(where: { $0.coordinateAccuracy != nil }) {
            add("radiuses", waypoints.map { $0.coordinateAccuracy.map(Self.fmt) ?? "unlimited" }.joined(separator: ";"))
        }
        if waypoints.contains(where: { $0.heading != nil }) {
            add("bearings", waypoints.map { w in w.heading.map { "\(Self.fmt($0)),\(Self.fmt(w.headingAccuracy ?? 45))" } ?? "" }.joined(separator: ";"))
        }
        if waypoints.contains(where: { !$0.allowsArrivingOnOppositeSide }) {
            add("approaches", waypoints.map { $0.allowsArrivingOnOppositeSide ? "unrestricted" : "curb" }.joined(separator: ";"))
        }
        if waypoints.dropFirst().dropLast().contains(where: { !$0.separatesLegs }) {
            add("waypoints", waypoints.indices.filter { $0 == 0 || $0 == waypoints.count - 1 || waypoints[$0].separatesLegs }.map(String.init).joined(separator: ";"))
        }
        if waypoints.contains(where: { $0.name != nil }) {
            add("waypoint_names", waypoints.filter { $0.separatesLegs || $0 === waypoints.first || $0 === waypoints.last }.map { $0.name ?? "" }.joined(separator: ";"))
        }
        if let tripIdentifier { add("trip", tripIdentifier) }
        return q
    }

    /// Legs start and end at these waypoints (the first, the last and every `separatesLegs` one).
    public var legSeparators: [Waypoint] {
        waypoints.enumerated().filter { $0.offset == 0 || $0.offset == waypoints.count - 1 || $0.element.separatesLegs }.map { $0.element }
    }

    public static func == (l: RouteOptions, r: RouteOptions) -> Bool {
        l.waypoints == r.waypoints && l.profileIdentifier == r.profileIdentifier && l.urlQueryItems == r.urlQueryItems
    }

    static func fmt(_ d: Double) -> String {
        var s = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), d)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }
}
