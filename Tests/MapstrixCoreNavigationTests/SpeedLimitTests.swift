import XCTest
@testable import MapstrixCoreNavigation

final class SpeedLimitTests: XCTestCase {
    /// The two-leg London route with `limits` on its first leg: 20 mph up to `change`, then unknown.
    private func route(change: Int, _ override: String? = nil) throws -> Route {
        let url = Bundle.module.url(forResource: "london-via-stop", withExtension: "json", subdirectory: "Fixtures")!
        let marker = #""via_waypoints":[]"#
        var parts = try String(contentsOf: url, encoding: .utf8).components(separatedBy: marker)
        let limits = (0..<2000).map { $0 < change ? #"{"speed":20,"unit":"mph"}"# : #"{"unknown":true}"# }.joined(separator: ",")
        parts[0] += override ?? #""annotation":{"maxspeed":[\#(limits)]},"#
        return try RouteResponse.from(json: Data(parts.joined(separator: marker).utf8), options: nil).routes![0]
    }

    func testFollowsTheRoadAndIsNilWhereUnknown() throws {
        let route = try route(change: 20)
        let tracker = RouteTracker(route: route)
        XCTAssertNil(tracker.initialProgress().currentLegProgress.currentSpeedLimit)
        let change = LegGeometry(route.legs[0].steps).cumulative[20]
        var seen = (known: 0, unknown: 0)
        for location in RouteSimulator(route: route).locations() {
            let p = tracker.update(location).routeProgress
            let known = p.legIndex == 0 && p.currentLegProgress.distanceTraveled < change
            // Step distances and the line differ by a few metres.
            if p.legIndex == 0 && abs(p.currentLegProgress.distanceTraveled - change) < 15 { continue }
            XCTAssertEqual(p.currentLegProgress.currentSpeedLimit, known ? Measurement(value: 20, unit: .milesPerHour) : nil)
            if known { seen.known += 1 } else { seen.unknown += 1 }
        }
        XCTAssertGreaterThan(seen.known, 3)
        XCTAssertGreaterThan(seen.unknown, 3)
    }

    func testNilOffTheRoute() throws {
        let route = try route(change: 2000)
        let tracker = RouteTracker(route: route)
        let start = RouteSimulator(route: route).locations()[3]
        XCTAssertNotNil(tracker.update(start).routeProgress.currentLegProgress.currentSpeedLimit)
        let away = CLLocation(latitude: start.coordinate.latitude + 0.01, longitude: start.coordinate.longitude)
        _ = tracker.update(away)
        XCTAssertNil(tracker.update(away).routeProgress.currentLegProgress.currentSpeedLimit)
    }

    func testReadsNoLimitAndSurvivesOddData() throws {
        let some = try route(change: 0, #""annotation":{"maxspeed":[{"none":true},{"speed":50,"unit":"km/h"},{}]},"#)
        let limits: [Measurement<UnitSpeed>?] = [Measurement(value: .infinity, unit: .kilometersPerHour), Measurement(value: 50, unit: .kilometersPerHour), nil]
        XCTAssertEqual(some.legs[0].segmentMaximumSpeedLimits, limits)
        XCTAssertNil(try route(change: 0, #""annotation":{"maxspeed":"soon"},"#).legs[0].segmentMaximumSpeedLimits)
        XCTAssertNil(some.legs[1].segmentMaximumSpeedLimits)
    }

    func testNavigationRequestsAskForLimits() {
        let points = [LocationCoordinate2D(latitude: 51.5, longitude: -0.1), LocationCoordinate2D(latitude: 51.5, longitude: -0.2)]
        let item = URLQueryItem(name: "annotations", value: "maxspeed")
        XCTAssertTrue(NavigationRouteOptions(coordinates: points).copy(with: points.map { Waypoint(coordinate: $0) }).urlQueryItems.contains(item))
        XCTAssertFalse(RouteOptions(coordinates: points).urlQueryItems.contains(item))
    }
}
