import Foundation

/// A trip the driver can start from the car screen, from wherever they are.
public struct CarRoute: Codable, Equatable {
    public struct Stop: Codable, Equatable {
        public var latitude: Double
        public var longitude: Double
        public var name: String?
        /// Stop here when true; pass through when false.
        public var separatesLegs: Bool

        public init(coordinate: LocationCoordinate2D, name: String? = nil, separatesLegs: Bool = true) {
            latitude = coordinate.latitude
            longitude = coordinate.longitude
            self.name = name
            self.separatesLegs = separatesLegs
        }

        fileprivate var waypoint: Waypoint {
            let w = Waypoint(coordinate: LocationCoordinate2D(latitude: latitude, longitude: longitude), name: name)
            w.separatesLegs = separatesLegs
            return w
        }
    }

    public var id: String
    public var title: String
    public var subtitle: String?
    public var destination: Stop
    public var waypoints: [Stop]

    public init(id: String, title: String, subtitle: String? = nil, destination: Stop, waypoints: [Stop] = []) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.destination = destination
        self.waypoints = waypoints
    }

    /// The request for this trip from `origin`.
    public func routeOptions(from origin: LocationCoordinate2D) -> NavigationRouteOptions {
        var end = destination
        end.name = end.name ?? title
        end.separatesLegs = true
        let options = NavigationRouteOptions(waypoints: [Waypoint(coordinate: origin)] + (waypoints + [end]).map(\.waypoint))
        options.includesAlternativeRoutes = false
        return options
    }
}

/// The trips offered on the CarPlay screen. Kept on the device, so the car can show them before the app has been opened on
/// the phone. Use from the main queue.
public enum CarRoutes {
    public static let didChange = Notification.Name("MapstrixCarRoutesDidChange")
    static let key = "com.mapstrix.carRoutes"
    static var defaults = UserDefaults.standard

    /// In the order to show them. CarPlay shows only the first dozen or so, fewer while driving.
    public static var all: [CarRoute] {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([CarRoute].self, from: $0) } ?? [] }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: key)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }
}
