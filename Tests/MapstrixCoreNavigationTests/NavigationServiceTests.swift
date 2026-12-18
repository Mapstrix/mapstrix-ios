import XCTest
@testable import MapstrixCoreNavigation

final class NavigationServiceTests: XCTestCase, NavigationServiceDelegate {
    var arrivals: [String?] = []
    var spoken = 0
    var progressUpdates = 0

    func navigationService(_ service: NavigationService, didArriveAt waypoint: Waypoint) -> Bool { arrivals.append(waypoint.name); return true }
    func navigationService(_ service: NavigationService, didPassSpokenInstructionPoint instruction: SpokenInstruction, routeProgress: RouteProgress) { spoken += 1 }
    func navigationService(_ service: NavigationService, didUpdate progress: RouteProgress, with location: CLLocation, rawLocation: CLLocation) { progressUpdates += 1 }

    func testReportsArrivalsAtEachStopWithNames() throws {
        let coords = [LocationCoordinate2D(latitude: 51.5072, longitude: -0.1276), LocationCoordinate2D(latitude: 51.5033, longitude: -0.1195),
                      LocationCoordinate2D(latitude: 51.5081, longitude: -0.0877)]
        let options = NavigationRouteOptions(coordinates: coords)
        let data = try Data(contentsOf: Bundle.module.url(forResource: "london-via-stop", withExtension: "json", subdirectory: "Fixtures")!)
        let response = try RouteResponse.from(json: data, options: options)
        let service = MapstrixNavigationService(routeResponse: response, routeOptions: options)
        service.delegate = self
        let notified = expectation(forNotification: .routeControllerProgressDidChange, object: service)
        notified.assertForOverFulfill = false
        for fix in RouteSimulator(route: response.routes![0]).locations() { service.locationManager(didUpdate: fix) }
        wait(for: [notified], timeout: 1)
        XCTAssertEqual(arrivals, ["Waterloo Bridge", "Finish"])
        XCTAssertGreaterThan(spoken, 5)
        XCTAssertGreaterThan(progressUpdates, 100)
        XCTAssertTrue(service.routeProgress.routeIsComplete)
    }
}
