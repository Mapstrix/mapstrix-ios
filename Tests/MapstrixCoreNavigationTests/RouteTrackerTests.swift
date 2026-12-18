import XCTest
@testable import MapstrixCoreNavigation

final class RouteTrackerTests: XCTestCase {
    func route(_ name: String, options: RouteOptions? = nil) -> Route {
        let data = try! Data(contentsOf: Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!)
        return try! RouteResponse.from(json: data, options: options).routes![0]
    }

    func drive(_ tracker: RouteTracker, _ fixes: [CLLocation]) -> [RouteTrackerUpdate] { fixes.map(tracker.update) }

    func moved(_ l: CLLocation, to c: LocationCoordinate2D, accuracy: Double? = nil, time: TimeInterval = 0) -> CLLocation {
        CLLocation(coordinate: c, altitude: 0, horizontalAccuracy: accuracy ?? l.horizontalAccuracy, verticalAccuracy: -1,
                   course: l.course, speed: l.speed, timestamp: l.timestamp.addingTimeInterval(time))
    }

    func testDrivesMultiLegRouteToTheEnd() {
        let route = route("london-via-stop")
        let tracker = RouteTracker(route: route)
        XCTAssertEqual(tracker.initialProgress().state, .initialized)
        let updates = drive(tracker, RouteSimulator(route: route).locations())

        XCTAssertFalse(updates.contains { $0.isOffRoute }, "never off-route on the route itself")
        XCTAssertEqual(updates.compactMap { $0.arrivedAtWaypointLegIndex }, [0])
        XCTAssertEqual(updates.filter { $0.arrivedAtFinalDestination }.count, 1)
        XCTAssertEqual(updates.last!.routeProgress.state, .complete)
        XCTAssertEqual(updates.last!.routeProgress.distanceRemaining, 0, accuracy: 1)

        let remaining = updates.map { $0.routeProgress.distanceRemaining }
        for (a, b) in zip(remaining, remaining.dropFirst()) { XCTAssertLessThanOrEqual(b, a + 0.5) }
        XCTAssertEqual(updates.first!.routeProgress.distanceRemaining, route.distance, accuracy: 30)

        let expectedVoice = route.legs.reduce(0) { $0 + $1.steps.reduce(0) { $0 + ($1.instructionsSpokenAlongStep?.count ?? 0) } }
        let spoken = updates.compactMap { $0.newSpokenInstruction }
        XCTAssertGreaterThanOrEqual(Double(spoken.count), Double(expectedVoice) * 0.9, "spoke \(spoken.count) of \(expectedVoice)")
        let bannerSteps = route.legs.reduce(0) { $0 + $1.steps.filter { !($0.instructionsDisplayedAlongStep ?? []).isEmpty }.count }
        XCTAssertGreaterThanOrEqual(updates.compactMap { $0.newVisualInstruction }.count, bannerSteps)
        XCTAssertNotNil(updates.first!.newVisualInstruction)
    }

    func testBannerFollowsDistanceToTheManeuver() {
        let route = route("london-alternatives")
        let tracker = RouteTracker(route: route)
        for u in drive(tracker, RouteSimulator(route: route).locations()) {
            let p = u.routeProgress
            guard p.state == .tracking else { continue }
            let step = p.currentLegProgress.currentStepProgress
            guard let banner = step.currentVisualInstruction else { continue }
            let stepBanners = step.step.instructionsDisplayedAlongStep ?? []
            XCTAssertTrue(stepBanners.contains { $0 === banner })
            let due = stepBanners.filter { $0.distanceAlongStep >= step.distanceRemaining }
            if let closest = due.map({ $0.distanceAlongStep }).min() { XCTAssertEqual(closest, banner.distanceAlongStep, accuracy: 0.001) }
        }
    }

    func testDetectsOffRouteAfterTwoFixesAndRecovers() {
        let route = route("london-alternatives")
        let fixes = RouteSimulator(route: route).locations()
        let tracker = RouteTracker(route: route)
        let half = fixes.count / 2
        _ = drive(tracker, Array(fixes[0..<half]))
        let here = fixes[half]
        func away(_ m: Double, _ t: TimeInterval) -> CLLocation {
            moved(here, to: here.coordinate.coordinate(at: m, facing: (here.course + 90).truncatingRemainder(dividingBy: 360)), time: t)
        }
        XCTAssertFalse(tracker.update(away(120, 1)).isOffRoute, "one fix is not enough")
        let second = tracker.update(away(150, 2))
        XCTAssertTrue(second.isOffRoute)
        XCTAssertTrue(second.offRouteChanged)
        XCTAssertEqual(second.routeProgress.state, .offRoute)
        XCTAssertNil(second.newSpokenInstruction)
        XCTAssertFalse(tracker.update(away(160, 3)).offRouteChanged)

        let back = tracker.update(fixes[half + 2])
        XCTAssertFalse(back.isOffRoute)
        XCTAssertTrue(back.offRouteChanged)
        XCTAssertEqual(back.routeProgress.state, .tracking)
    }

    func testGPSNoiseAndSingleJumpsDoNotTriggerOffRoute() {
        let route = route("london-via-stop")
        var rng = SeededRandom(seed: 42)
        let truth = RouteSimulator(route: route).locations()
        let noisy = truth.enumerated().map { i, l -> CLLocation in
            let jitter = i == 40 ? 250 : rng.next() * 15
            return moved(l, to: l.coordinate.coordinate(at: jitter, facing: rng.next() * 360), accuracy: 12)
        }
        let updates = drive(RouteTracker(route: route), noisy)
        XCTAssertFalse(updates.contains { $0.isOffRoute })
        XCTAssertEqual(updates.filter { $0.arrivedAtFinalDestination }.count, 1)
        let tracked = updates.indices.filter { updates[$0].routeProgress.state == .tracking && $0 != 40 }
        let raw = tracked.map { noisy[$0].coordinate.distance(to: truth[$0].coordinate) }.reduce(0, +) / Double(tracked.count)
        let snapped = tracked.map { updates[$0].location.coordinate.distance(to: truth[$0].coordinate) }.reduce(0, +) / Double(tracked.count)
        XCTAssertLessThan(snapped, raw * 0.75, "snapped \(snapped) vs raw \(raw)")
    }

    func testLoopRouteDoesNotArriveWhileWaitingNearTheStart() {
        // Test routes start and end at the test centre, 5 m apart. Waiting in the car park, off the
        // route line, must not match the end of the loop and report arrival before the drive begins.
        let route = route("aberystwyth-loop")
        let start = RouteSimulator(route: route).locations()[0]
        var spots = [LocationCoordinate2D(latitude: 52.411708, longitude: -4.081118)]
        for d in [40.0, 60.0, 90.0] { for b in stride(from: 0.0, to: 360, by: 30) { spots.append(start.coordinate.coordinate(at: d, facing: b)) } }
        for spot in spots {
            let tracker = RouteTracker(route: route)
            let updates = (0..<5).map { tracker.update(moved(start, to: spot, time: TimeInterval($0))) }
            XCTAssertFalse(updates.contains { $0.arrivedAtFinalDestination }, "arrived while waiting at \(spot)")
            XCTAssertGreaterThan(updates.last!.routeProgress.distanceRemaining, route.distance - 500)
        }
        let updates = drive(RouteTracker(route: route), RouteSimulator(route: route).locations())
        XCTAssertEqual(updates.filter { $0.arrivedAtFinalDestination }.count, 1)
    }

    func testStartingAwayFromTheRouteIsOffRoute() {
        let route = route("london-alternatives")
        let start = RouteSimulator(route: route).locations()[0]
        let far = start.coordinate.coordinate(at: 400, facing: 180)
        let tracker = RouteTracker(route: route)
        _ = tracker.update(moved(start, to: far))
        let u = tracker.update(moved(start, to: far, time: 1))
        XCTAssertTrue(u.isOffRoute)
        XCTAssertEqual(u.location.coordinate.latitude, far.latitude, accuracy: 1e-9)
    }

    func testRerouteKeepsUnreachedPassThroughPointsAndStops() {
        let coords = [
            LocationCoordinate2D(latitude: 51.5072, longitude: -0.1276), LocationCoordinate2D(latitude: 51.5033, longitude: -0.1195),
            LocationCoordinate2D(latitude: 51.5090, longitude: -0.1050), LocationCoordinate2D(latitude: 51.5081, longitude: -0.0877),
        ]
        let options = NavigationRouteOptions(coordinates: coords)
        options.waypoints[1].separatesLegs = false
        options.waypoints[2].separatesLegs = false
        options.waypoints[0].name = "Home"
        options.waypoints[3].name = "Office"
        let route = route("london-through-points", options: options)
        let vias = route.legs[0].viaWaypoints!
        XCTAssertEqual(vias.map { $0.waypointIndex }, [1, 2])

        let tracker = RouteTracker(route: route, routeOptions: options)
        var last: RouteTrackerUpdate!
        for f in RouteSimulator(route: route).locations() {
            last = tracker.update(f)
            if last.routeProgress.currentLegProgress.distanceTraveled > vias[0].distanceFromStart + 100 { break }
        }
        let here = last.location
        let updated = last.routeProgress.reroutingOptions(from: here)!
        XCTAssertTrue(updated is NavigationRouteOptions)
        XCTAssertEqual(updated.waypoints.count, 3)
        XCTAssertEqual(updated.waypoints[0].coordinate.latitude, here.coordinate.latitude)
        XCTAssertTrue(updated.waypoints[1] === options.waypoints[2])
        XCTAssertTrue(updated.waypoints[2] === options.waypoints[3])
        let q = Dictionary(uniqueKeysWithValues: updated.urlQueryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["waypoints"], "0;2")
        XCTAssertEqual(q["waypoint_names"], ";Office")
        XCTAssertEqual(updated.waypoints[0].heading!, here.course, accuracy: 0.001)
        XCTAssertTrue(q["bearings"]!.hasSuffix(",45;;"))
    }

    func testRerouteOnSecondLegDropsFinishedStops() {
        let coords = [LocationCoordinate2D(latitude: 51.5072, longitude: -0.1276), LocationCoordinate2D(latitude: 51.5033, longitude: -0.1195),
                      LocationCoordinate2D(latitude: 51.5081, longitude: -0.0877)]
        let options = NavigationRouteOptions(coordinates: coords)
        zip(options.waypoints, ["Start", "Waterloo Bridge", "Finish"]).forEach { $0.name = $1 }
        let route = route("london-via-stop", options: options)
        let tracker = RouteTracker(route: route, routeOptions: options)
        var last: RouteTrackerUpdate!
        for f in RouteSimulator(route: route).locations() {
            last = tracker.update(f)
            if last.routeProgress.legIndex == 1 && last.routeProgress.currentLegProgress.distanceTraveled > 200 { break }
        }
        let updated = last.routeProgress.reroutingOptions(from: last.location)!
        XCTAssertEqual(updated.waypoints.count, 2)
        XCTAssertEqual(updated.waypoints[1].name, "Finish")
        XCTAssertEqual(last.routeProgress.remainingWaypoints.map { $0.name }, ["Finish"])
    }
}

/// Deterministic generator for the noise test.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}
