import XCTest
@testable import MapstrixDirections

final class StubProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?
    static var lastRequest: URLRequest?
    static var lastBody: Data?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        if let stream = request.httpBodyStream {
            stream.open(); var data = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
            stream.close(); Self.lastBody = data
        } else { Self.lastBody = request.httpBody }
        let (code, data) = Self.handler!(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func fixture(_ name: String) -> Data {
    try! Data(contentsOf: Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!)
}

final class DirectionsTests: XCTestCase {
    let host = URL(string: "https://api.example.test")!
    let london = [
        LocationCoordinate2D(latitude: 51.5072, longitude: -0.1276),
        LocationCoordinate2D(latitude: 51.5033, longitude: -0.1195),
        LocationCoordinate2D(latitude: 51.5081, longitude: -0.0877),
    ]

    func directions() -> Directions {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return Directions(credentials: Credentials(accessToken: "pk.test", host: host), urlSession: URLSession(configuration: config))
    }

    func calculate(_ options: RouteOptions, status: Int = 200, body: Data) -> Result<RouteResponse, DirectionsError> {
        StubProtocol.handler = { _ in (status, body) }
        let done = expectation(description: "done")
        var result: Result<RouteResponse, DirectionsError>!
        directions().calculate(options) { _, r in result = r; done.fulfill() }
        wait(for: [done], timeout: 10)
        return result
    }

    func testParsesProductionResponse() throws {
        let r = try RouteResponse.from(json: fixture("london-alternatives"))
        XCTAssertEqual(r.code, "Ok")
        XCTAssertEqual(r.routes?.count, 3)
        let route = r.routes![0]
        XCTAssertEqual(r.routes![1].routeIndex, 1)
        XCTAssertGreaterThan(route.distance, 2_000)
        XCTAssertEqual(route.speechLocale?.identifier, "en-GB")
        let step = route.legs[0].steps[0]
        XCTAssertEqual(step.maneuverType, .depart)
        XCTAssertEqual(step.drivingSide, .left)
        XCTAssertNotNil(step.instructionsDisplayedAlongStep?.first?.primaryInstruction.text)
        XCTAssertFalse(route.legs[0].steps[1].instructionsSpokenAlongStep!.first!.text.isEmpty)
        let shapeLength = route.shape!.distance()
        XCTAssertEqual(shapeLength, route.distance, accuracy: route.distance * 0.02)
        XCTAssertEqual(r.waypoints![0].coordinate.longitude, -0.12, accuracy: 0.02)
        XCTAssertEqual(r.waypoints![0].coordinate.latitude, 51.5, accuracy: 0.02)
    }

    func testMultiLegResponseLinksWaypointsToLegs() throws {
        let r = try RouteResponse.from(json: fixture("london-via-stop"))
        let route = r.routes![0]
        XCTAssertEqual(route.legs.count, 2)
        XCTAssertEqual(r.waypoints!.map { $0.name }, ["Start", "Waterloo Bridge", "Finish"])
        XCTAssertEqual(route.legs[0].steps.last!.maneuverType, .arrive)
        XCTAssertEqual(route.legs[0].destination?.name, "Waterloo Bridge")
        XCTAssertEqual(route.legs[1].source?.name, "Waterloo Bridge")
    }

    func testViaWaypointsDecode() throws {
        let r = try RouteResponse.from(json: fixture("london-through-points"))
        XCTAssertEqual(r.routes![0].legs[0].viaWaypoints!.map { $0.waypointIndex }, [1, 2])
    }

    func testURLMatchesMapboxShape() {
        let w = london.map { Waypoint(coordinate: $0) }
        w[1].separatesLegs = false
        w[0].name = "Home"; w[2].name = "Office"
        w[0].heading = 90
        let options = NavigationRouteOptionsLike(waypoints: w)
        options.locale = Locale(identifier: "en_GB")
        let url = directions().url(forCalculating: options).absoluteString
        XCTAssertTrue(url.hasPrefix("https://api.example.test/directions/v5/mapbox/driving-traffic/-0.1276,51.5072;-0.1195,51.5033;-0.0877,51.5081?"), url)
        for part in ["steps=true", "geometries=polyline6", "overview=full", "banner_instructions=true", "voice_instructions=true",
                     "voice_units=imperial", "language=en-GB", "waypoints=0;2", "waypoint_names=Home;Office", "bearings=90,45;;",
                     "roundabout_exits=true", "access_token=pk.test"] {
            XCTAssertTrue(url.removingPercentEncoding!.contains(part), "missing \(part) in \(url)")
        }
    }

    func testSuccessfulCallLinksOptions() throws {
        let options = NavigationRouteOptionsLike(coordinates: london)
        let r = try calculate(options, body: fixture("london-via-stop")).get()
        XCTAssertTrue(r.options === options)
        XCTAssertEqual(StubProtocol.lastRequest?.httpMethod, "GET")
        XCTAssertTrue(StubProtocol.lastRequest!.url!.absoluteString.contains("access_token=pk.test"))
    }

    func testLongRequestsUsePOST() throws {
        let many = (0..<100).map { LocationCoordinate2D(latitude: 51.5 + Double($0) * 0.001, longitude: -0.12 - Double($0) * 0.0013) }
        let options = NavigationRouteOptionsLike(coordinates: many)
        options.waypoints.forEach { $0.name = String(repeating: "A long stop name ", count: 6) }
        _ = try calculate(options, body: fixture("london-via-stop")).get()
        XCTAssertEqual(StubProtocol.lastRequest?.httpMethod, "POST")
        let body = String(data: StubProtocol.lastBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("coordinates="))
        XCTAssertTrue(body.contains("steps=true"))
    }

    func testNoRouteIsAFailureWithTheCode() {
        let body = #"{"code":"NoSegment","message":"No road near coordinate","routes":[]}"#.data(using: .utf8)!
        let r = calculate(NavigationRouteOptionsLike(coordinates: london), status: 422, body: body)
        XCTAssertEqual(r.failureValue, .unableToRoute(code: "NoSegment", message: "No road near coordinate"))
    }

    func testBadTokenIsInvalidAccessToken() {
        let body = #"{"message":"Not Authorized - Invalid Token"}"#.data(using: .utf8)!
        XCTAssertEqual(calculate(NavigationRouteOptionsLike(coordinates: london), status: 401, body: body).failureValue, .invalidAccessToken)
    }

    func testPolylineRoundTrip() throws {
        let line = try RouteResponse.from(json: fixture("london-alternatives")).routes![0].shape!.coordinates
        let again = try Polyline.decode(Polyline.encode(line, precision: 6), precision: 6)
        XCTAssertEqual(again.count, line.count)
        XCTAssertEqual(again.last!.latitude, line.last!.latitude, accuracy: 1e-6)
    }
}

/// Navigation defaults, without depending on MapstrixCoreNavigation.
final class NavigationRouteOptionsLike: RouteOptions {
    override init(waypoints: [Waypoint], profileIdentifier: ProfileIdentifier? = .automobileAvoidingTraffic) {
        super.init(waypoints: waypoints, profileIdentifier: profileIdentifier)
        includesSteps = true; routeShapeResolution = .full; includesSpokenInstructions = true
        includesVisualInstructions = true; includesExitRoundaboutManeuver = true
    }
}

extension Result {
    var failureValue: Failure? { if case .failure(let e) = self { return e } else { return nil } }
}
