import Foundation

/// A stop or pass-through point on a route, like MapboxDirections' `Waypoint`.
public final class Waypoint: Codable, Equatable, CustomStringConvertible {
    public let coordinate: LocationCoordinate2D
    /// How far the coordinate may be snapped to a road, in metres (`radiuses`). Nil means unlimited.
    public var coordinateAccuracy: LocationDistance?
    public var name: String?
    /// True: the route stops here and `didArriveAt` fires. False: the route passes through (`waypoints=`).
    public var separatesLegs: Bool = true
    /// Arrive on either side of the road (`approaches=unrestricted`); false means the driving side (`curb`).
    public var allowsArrivingOnOppositeSide: Bool = true
    /// Direction of travel at this point (`bearings=`), with `headingAccuracy` tolerance.
    public var heading: LocationDirection?
    public var headingAccuracy: LocationDirection?
    /// Metres between the requested coordinate and where it snapped (response waypoints only).
    public internal(set) var snappedDistance: LocationDistance?

    public init(coordinate: LocationCoordinate2D, coordinateAccuracy: LocationDistance? = nil, name: String? = nil) {
        self.coordinate = coordinate
        self.coordinateAccuracy = coordinateAccuracy
        self.name = name
    }

    public convenience init(location: CLLocation, heading: CLHeading? = nil, name: String? = nil) {
        self.init(coordinate: location.coordinate, coordinateAccuracy: location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil, name: name)
        if location.course >= 0 { self.heading = location.course; headingAccuracy = 45 }
    }

    enum CodingKeys: String, CodingKey { case name, location, distance }

    public required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let ll = try c.decode([Double].self, forKey: .location)
        coordinate = LocationCoordinate2D(latitude: ll[1], longitude: ll[0])
        name = try c.decodeIfPresent(String.self, forKey: .name)
        snappedDistance = try c.decodeIfPresent(Double.self, forKey: .distance)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode([coordinate.longitude, coordinate.latitude], forKey: .location)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(snappedDistance, forKey: .distance)
    }

    public static func == (l: Waypoint, r: Waypoint) -> Bool {
        l.coordinate.latitude == r.coordinate.latitude && l.coordinate.longitude == r.coordinate.longitude
            && l.name == r.name && l.separatesLegs == r.separatesLegs
    }

    public var description: String { name ?? "<\(coordinate.latitude), \(coordinate.longitude)>" }
}
