import Foundation

/// Decides when a trip starts, for usage counting. One trip is one guided journey to a destination, with any
/// number of stops and reroutes. Stopping and starting again towards the same place within `resumeInterval`
/// is the same trip. Simulated drives are not counted. Main queue only.
final class TripMeter {
    static let resumeInterval: TimeInterval = 5 * 60
    /// Outlives the service, which apps recreate with the screen.
    private static var paused: (id: String, destination: LocationCoordinate2D, at: Date)?

    /// The trip under way, sent with its reroutes.
    private(set) var tripIdentifier: String?
    private var destination: LocationCoordinate2D?
    private var arrived = false
    private let now: () -> Date
    private let report: (String) -> Void

    init(now: @escaping () -> Date = Date.init, report: @escaping (String) -> Void) {
        self.now = now
        self.report = report
    }

    /// The app set a route; not called for reroutes.
    func routeSet(to newDestination: LocationCoordinate2D?) {
        if let a = newDestination, let b = destination, Self.same(a, b), !arrived { return }
        tripIdentifier = nil
        arrived = false
        destination = newDestination
    }

    /// A real location arrived while guiding.
    func guiding() {
        guard tripIdentifier == nil, !arrived, let destination else { return }
        var id = UUID().uuidString.lowercased()
        if let p = Self.paused, Self.same(p.destination, destination), now().timeIntervalSince(p.at) < Self.resumeInterval { id = p.id }
        Self.paused = nil
        tripIdentifier = id
        report(id)
    }

    func finished() {
        tripIdentifier = nil
        arrived = true
    }

    func stopped() {
        if let tripIdentifier, let destination { Self.paused = (tripIdentifier, destination, now()) }
        tripIdentifier = nil
        arrived = false
    }

    static func forget() { paused = nil }

    private static func same(_ a: LocationCoordinate2D, _ b: LocationCoordinate2D) -> Bool {
        a.latitude == b.latitude && a.longitude == b.longitude
    }
}

/// Tells the Mapstrix API that a trip started: a random id, with no route or location. Guidance never waits for it.
/// Without a connection it tries again a few times; repeats are counted once.
enum TripReporter {
    static let retryDelays: [TimeInterval] = [10, 60, 300, 900]

    static func request(tripIdentifier: String, credentials: Credentials) -> URLRequest? {
        guard let token = credentials.accessToken, !token.isEmpty,
              var url = URLComponents(url: credentials.host.appendingPathComponent("navigation/v1/trips"), resolvingAgainstBaseURL: false) else { return nil }
        url.queryItems = [URLQueryItem(name: "access_token", value: token)]
        var request = URLRequest(url: url.url!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("trip=\(tripIdentifier)".utf8)
        return request
    }

    static func report(tripIdentifier: String, credentials: Credentials, attempt: Int = 0) {
        guard let request = request(tripIdentifier: tripIdentifier, credentials: credentials) else { return }
        URLSession.shared.dataTask(with: request) { _, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0 // 0: no answer
            guard status == 0 || status == 429 || status >= 500, retryDelays.indices.contains(attempt) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + retryDelays[attempt]) {
                report(tripIdentifier: tripIdentifier, credentials: credentials, attempt: attempt + 1)
            }
        }.resume()
    }
}
