import Foundation

/// Route options with what turn-by-turn navigation needs, like MapboxCoreNavigation's `NavigationRouteOptions`:
/// steps, full polyline6 shape, banner and spoken instructions, roundabout exits, alternatives.
open class NavigationRouteOptions: RouteOptions {
    public override init(waypoints: [Waypoint], profileIdentifier: ProfileIdentifier? = .automobileAvoidingTraffic) {
        super.init(waypoints: waypoints, profileIdentifier: profileIdentifier)
        includesSteps = true
        routeShapeResolution = .full
        shapeFormat = .polyline6
        includesSpokenInstructions = true
        includesVisualInstructions = true
        includesExitRoundaboutManeuver = true
        includesAlternativeRoutes = true
        attributeOptions = .maximumSpeedLimit
    }

    public convenience init(coordinates: [LocationCoordinate2D], profileIdentifier: ProfileIdentifier? = .automobileAvoidingTraffic) {
        self.init(waypoints: coordinates.map { Waypoint(coordinate: $0) }, profileIdentifier: profileIdentifier)
    }

    open override func copy(with waypoints: [Waypoint]) -> RouteOptions {
        let o = NavigationRouteOptions(waypoints: waypoints, profileIdentifier: profileIdentifier)
        o.copySettings(from: self)
        return o
    }
}
