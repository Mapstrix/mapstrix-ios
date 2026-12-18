import XCTest
@testable import MapstrixCoreNavigation

final class TripMeterTests: XCTestCase {
    private let home = LocationCoordinate2D(latitude: 51.5, longitude: -0.1)
    private let work = LocationCoordinate2D(latitude: 51.6, longitude: -0.2)
    private var time = Date(timeIntervalSince1970: 0)
    private var reported: [String] = []
    private func meter() -> TripMeter { TripMeter(now: { self.time }, report: { self.reported.append($0) }) }

    override func setUp() { TripMeter.forget() }

    func testOneTripPerJourney() {
        let m = meter()
        m.guiding()
        XCTAssertEqual(reported.count, 0, "no route yet")
        m.routeSet(to: home)
        for _ in 0..<3 { m.guiding() }
        m.routeSet(to: home) // an alternative to the same place
        m.guiding()
        XCTAssertEqual(reported, [m.tripIdentifier!])
    }

    func testNewDestinationOrNewDriveAfterArrivalIsANewTrip() {
        let m = meter()
        m.routeSet(to: home); m.guiding()
        m.routeSet(to: work); m.guiding()
        XCTAssertEqual(Set(reported).count, 2)
        m.finished()
        m.guiding() // parked, GPS still running
        XCTAssertNil(m.tripIdentifier)
        XCTAssertEqual(reported.count, 2)
        m.routeSet(to: work); m.guiding()
        XCTAssertEqual(Set(reported).count, 3)
    }

    func testARecreatedScreenContinuesTheTrip() {
        let first = meter(); first.routeSet(to: home); first.guiding(); first.stopped()
        time += 60
        let second = meter(); second.routeSet(to: home); second.guiding(); second.stopped()
        XCTAssertEqual(Set(reported).count, 1, "same id, which the API counts once")
        time += TripMeter.resumeInterval
        let third = meter(); third.routeSet(to: home); third.guiding()
        XCTAssertEqual(Set(reported).count, 2)
    }

    func testReportCarriesOnlyTheIdAndToken() throws {
        let credentials = Credentials(accessToken: "pk.x", host: URL(string: "https://api.test")!)
        let r = try XCTUnwrap(TripReporter.request(tripIdentifier: "id-1", credentials: credentials))
        XCTAssertEqual(r.url?.absoluteString, "https://api.test/navigation/v1/trips?access_token=pk.x")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.httpBody.map { String(decoding: $0, as: UTF8.self) }, "trip=id-1")
    }

    func testReroutesNameTheTrip() {
        let options = RouteOptions(coordinates: [home, work])
        XCTAssertFalse(options.urlQueryItems.contains { $0.name == "trip" })
        options.tripIdentifier = "id-1"
        XCTAssertTrue(options.urlQueryItems.contains(URLQueryItem(name: "trip", value: "id-1")))
        XCTAssertNil(options.copy(with: options.waypoints).tripIdentifier)
    }
}

/// Catches requests to trips.test, so the whole service can be tested without a network.
private final class TripStub: URLProtocol {
    static var requests: [URLRequest] = []
    static var onRequest: (() -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "trips.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let request = self.request
        DispatchQueue.main.async { Self.requests.append(request); Self.onRequest?() }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class TripServiceTests: XCTestCase {
    override func setUp() {
        TripMeter.forget()
        TripStub.requests = []
        URLProtocol.registerClass(TripStub.self)
    }
    override func tearDown() {
        TripStub.onRequest = nil
        URLProtocol.unregisterClass(TripStub.self)
    }

    private func service(simulating: SimulationMode) throws -> (MapstrixNavigationService, Route) {
        let options = NavigationRouteOptions(coordinates: [
            LocationCoordinate2D(latitude: 51.5072, longitude: -0.1276), LocationCoordinate2D(latitude: 51.5033, longitude: -0.1195),
            LocationCoordinate2D(latitude: 51.5081, longitude: -0.0877)])
        let data = try Data(contentsOf: Bundle.module.url(forResource: "london-via-stop", withExtension: "json", subdirectory: "Fixtures")!)
        let response = try RouteResponse.from(json: data, options: options)
        let directions = Directions(credentials: Credentials(accessToken: "pk.x", host: URL(string: "https://trips.test")!))
        return (MapstrixNavigationService(routeResponse: response, routeOptions: options, directions: directions, simulating: simulating), response.routes![0])
    }

    func testAWholeDriveWithAStopReportsOneTrip() throws {
        let (service, route) = try service(simulating: .never)
        let reported = expectation(description: "trip reported")
        TripStub.onRequest = { reported.fulfill() } // a second report fails the test
        service.start()
        for fix in RouteSimulator(route: route).locations() { service.locationManager(didUpdate: fix) }
        wait(for: [reported], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        service.stop()
        XCTAssertEqual(TripStub.requests.map { $0.url?.path }, ["/navigation/v1/trips"])
    }

    func testSimulatedDrivesAreNotReported() throws {
        let (service, route) = try service(simulating: .always)
        service.start()
        for fix in RouteSimulator(route: route).locations().prefix(50) { service.locationManager(didUpdate: fix) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        service.stop()
        XCTAssertEqual(TripStub.requests.count, 0)
    }
}
