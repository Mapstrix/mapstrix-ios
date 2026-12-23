import XCTest
@testable import MapstrixCoreNavigation

final class RoadClosureTests: XCTestCase, NavigationServiceDelegate {
    var warned: [UpcomingRoadClosure] = []
    var detours = 0

    func navigationService(_ service: NavigationService, didApproach roadClosure: UpcomingRoadClosure, routeProgress: RouteProgress) { warned.append(roadClosure) }
    func navigationService(_ service: NavigationService, didRerouteAlong route: Route, at location: CLLocation?, proactive: Bool) { if proactive { detours += 1 } }

    static func incident(_ id: String, _ start: Int, _ end: Int, closed: Bool = true) -> String {
        #"{"id":"\#(id)","type":"road_closure","closed":\#(closed),"description":"Closed","affected_road_names":["A1"],"geometry_index_start":\#(start),"geometry_index_end":\#(end)}"#
    }

    /// The two-leg London route with `incidents` on each leg.
    static func json(_ incidents: [String]) -> Data {
        let url = Bundle.module.url(forResource: "london-via-stop", withExtension: "json", subdirectory: "Fixtures")!
        var parts = try! String(contentsOf: url, encoding: .utf8).components(separatedBy: #""via_waypoints":[]"#)
        for (i, list) in incidents.enumerated() { parts[i] += #""incidents":[\#(list)],"# }
        return Data(parts.joined(separator: #""via_waypoints":[]"#).utf8)
    }

    func route(_ incidents: [String]) throws -> Route { try RouteResponse.from(json: Self.json(incidents), options: nil).routes![0] }

    func testWarnsOnceAndCountsDownAcrossAStop() throws {
        // 20 points into the second leg: seen from the first leg, before the stop.
        let route = try route(["", Self.incident("a", 20, 25)])
        let updates = RouteSimulator(route: route).locations().map(RouteTracker(route: route).update)
        let new = updates.enumerated().filter { $0.element.newRoadClosure != nil }
        XCTAssertEqual(new.count, 1)
        XCTAssertLessThanOrEqual(new[0].element.newRoadClosure!.distance, 800)
        XCTAssertGreaterThan(new[0].element.newRoadClosure!.distance, 600)
        let shown = updates.enumerated().filter { $0.element.routeProgress.upcomingRoadClosure != nil }
        XCTAssertEqual(shown.map(\.offset), Array(new[0].offset..<(new[0].offset + shown.count)), "shown without gaps")
        let distances = shown.map { $0.element.routeProgress.upcomingRoadClosure!.distance }
        for (a, b) in zip(distances, distances.dropFirst()) { XCTAssertLessThanOrEqual(b, a + 1) }
        XCTAssertEqual(distances.last!, 0)
        XCTAssertNil(updates.last!.routeProgress.upcomingRoadClosure)
        let leg = LegGeometry(route.legs[1].steps)
        XCTAssertEqual(distances[0], new[0].element.routeProgress.currentLegProgress.distanceRemaining + leg.cumulative[20], accuracy: 25)
    }

    func testIgnoresOpenRoadsAndUnreadableIncidents() throws {
        let open = try route([Self.incident("a", 20, 25, closed: false)])
        let updates = RouteSimulator(route: open).locations().map(RouteTracker(route: open).update)
        XCTAssertFalse(updates.contains { $0.routeProgress.upcomingRoadClosure != nil })
        let odd = try route([#"{"id":5}"#])
        XCTAssertEqual(odd.legs.count, 2)
        XCTAssertNil(odd.legs[0].incidents)
        let outside = try route([Self.incident("a", 5000, 9000)])
        _ = RouteSimulator(route: outside).locations().map(RouteTracker(route: outside).update)
    }

    func testDetoursOnlyWhenAsked() throws {
        let options = NavigationRouteOptions(coordinates: [LocationCoordinate2D(latitude: 51.5072, longitude: -0.1276),
                                                           LocationCoordinate2D(latitude: 51.5033, longitude: -0.1195), LocationCoordinate2D(latitude: 51.5081, longitude: -0.0877)])
        XCTAssertFalse(options.urlQueryItems.contains { $0.name == "closures" })
        let closed = Self.json([Self.incident("a", 20, 25)])
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubServer.self]
        let directions = Directions(credentials: Credentials(accessToken: "pk.test"), urlSession: URLSession(configuration: config))
        let service = MapstrixNavigationService(routeResponse: try RouteResponse.from(json: closed, options: options), routeOptions: options, directions: directions, simulating: .always)
        service.delegate = self
        service.start()
        defer { service.stop() }
        let before = service.route
        for fix in RouteSimulator(route: before).locations().prefix(5) { service.locationManager(didUpdate: fix) }
        XCTAssertEqual(warned.count, 1)

        func ask(_ answer: Data) -> Bool {
            StubServer.answer = answer
            var result: Bool?
            let done = expectation(description: "answered")
            service.requestDetour { result = $0; done.fulfill() }
            wait(for: [done], timeout: 5)
            return result!
        }
        XCTAssertFalse(ask(closed), "no better: keeps the route")
        XCTAssertTrue(service.route === before)
        XCTAssertTrue(StubServer.lastURL!.query!.contains("closures=avoid"))
        XCTAssertTrue(ask(Self.json([])))
        XCTAssertFalse(service.route === before)
        XCTAssertEqual(detours, 1)
        XCTAssertTrue(service.routeProgress.reroutingOptions(from: service.rawLocation!)!.avoidsRoadClosures, "later reroutes avoid closures too")
        XCTAssertFalse(options.avoidsRoadClosures, "the app's own options are left alone")
    }
}

final class StubServer: URLProtocol {
    static var answer = Data()
    static var lastURL: URL?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastURL = request.url
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.answer)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
