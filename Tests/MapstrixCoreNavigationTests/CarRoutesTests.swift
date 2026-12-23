import XCTest
@testable import MapstrixCoreNavigation

final class CarRoutesTests: XCTestCase {
    private let route = CarRoute(id: "1", title: "Route 1", subtitle: "7 miles", destination: .init(coordinate: .init(latitude: 51.5, longitude: -0.1), separatesLegs: false),
                                 waypoints: [.init(coordinate: .init(latitude: 51.6, longitude: 0.1), separatesLegs: false), .init(coordinate: .init(latitude: 51.7, longitude: 0.2), name: "Shop")])

    func testRoutesSurviveBeingStored() {
        let suite = "CarRoutesTests"
        CarRoutes.defaults = UserDefaults(suiteName: suite)!
        defer { CarRoutes.defaults.removePersistentDomain(forName: suite); CarRoutes.defaults = .standard }
        XCTAssertEqual(CarRoutes.all, [])
        let changed = expectation(forNotification: CarRoutes.didChange, object: nil)
        CarRoutes.all = [route]
        wait(for: [changed], timeout: 1)
        XCTAssertEqual(CarRoutes.all, [route])
        CarRoutes.defaults.set(Data("oops".utf8), forKey: CarRoutes.key)
        XCTAssertEqual(CarRoutes.all, [])
    }

    func testStartsFromTheDriverAndEndsAtTheNamedDestination() {
        let options = route.routeOptions(from: .init(latitude: 51, longitude: 0))
        XCTAssertEqual(options.waypoints.map(\.coordinate.latitude), [51, 51.6, 51.7, 51.5])
        XCTAssertEqual(options.waypoints.map(\.separatesLegs), [true, false, true, true])
        XCTAssertEqual(options.waypoints.last?.name, "Route 1")
        XCTAssertFalse(options.includesAlternativeRoutes)
    }
}
