import Foundation

extension RouteProgress {
    /// A pass-through point counts as reached this many metres before its position on the leg.
    static let passedMargin: LocationDistance = 15
    /// Heading tolerance sent with the user's course.
    static let headingTolerance: LocationDirection = 45

    /// Options for a reroute, like MapboxCoreNavigation's `reroutingOptions(from:)`: start at `location`
    /// (with its heading), keep the current leg's pass-through points not reached yet, then every later
    /// waypoint. Stops keep their names and settings.
    public func reroutingOptions(from location: CLLocation) -> RouteOptions? {
        guard let options = routeOptions else { return nil }
        let all = options.waypoints
        // Index in `all` of each leg boundary.
        let stops = all.indices.filter { $0 == 0 || $0 == all.count - 1 || all[$0].separatesLegs }
        guard legIndex + 1 < stops.count else { return nil }
        let legEnd = stops[legIndex + 1]
        let via = currentLeg.viaWaypoints ?? []
        let traveled = currentLegProgress.distanceTraveled
        let inLeg = ((stops[legIndex] + 1)..<legEnd).filter { idx in
            guard let silent = via.first(where: { $0.waypointIndex == idx }) else { return true }
            return silent.distanceFromStart > traveled + Self.passedMargin
        }
        let kept = (inLeg + Array(legEnd..<all.count)).map { all[$0] }

        let origin = Waypoint(coordinate: location.coordinate, name: nil)
        if location.course >= 0 {
            origin.heading = location.course
            origin.headingAccuracy = Self.headingTolerance
        }
        return options.copy(with: [origin] + kept)
    }
}
