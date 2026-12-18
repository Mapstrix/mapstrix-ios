import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Token and host, like MapboxDirections' `Credentials`.
public struct Credentials: Equatable {
    public let accessToken: String?
    public let host: URL

    /// Defaults to `Mapstrix.accessToken` / `Mapstrix.baseURL` (configure or Info.plist `MapstrixAccessToken`).
    public init(accessToken: String? = nil, host: URL? = nil) {
        self.accessToken = accessToken ?? Mapstrix.accessToken
        self.host = host ?? Mapstrix.baseURL
    }
}

public enum DirectionsError: LocalizedError, Equatable {
    case noData
    case invalidResponse(String)
    /// 401: missing or wrong token.
    case invalidAccessToken
    case rateLimited
    /// The API answered with a Directions error code (`NoRoute`, `NoSegment`, `InvalidInput`, …).
    case unableToRoute(code: String, message: String?)
    case network(String)
    case server(statusCode: Int, message: String?)

    public var errorDescription: String? {
        switch self {
        case .noData: return "No data"
        case .invalidResponse(let m): return "Invalid response: \(m)"
        case .invalidAccessToken: return "Not Authorized - Invalid Token"
        case .rateLimited: return "Rate limit exceeded"
        case .unableToRoute(let code, let message): return message ?? code
        case .network(let m): return m
        case .server(let code, let message): return message ?? "HTTP \(code)"
        }
    }
}

/// Directions API client, shaped like MapboxDirections' `Directions`:
///
///     Directions.shared.calculate(options) { session, result in … }
///
/// Long coordinate lists switch to POST automatically (the API accepts up to about 100 coordinates).
open class Directions {
    public typealias Session = (options: RouteOptions, credentials: Credentials)
    public typealias RouteCompletionHandler = (_ session: Session, _ result: Result<RouteResponse, DirectionsError>) -> Void

    public static let maximumGETURLLength = 8_000

    /// Uses `Mapstrix.configure` / Info.plist credentials at call time.
    public static var shared: Directions { Directions() }

    private let fixedCredentials: Credentials?
    public var credentials: Credentials { fixedCredentials ?? Credentials() }
    private let urlSession: URLSession

    public init(credentials: Credentials? = nil, urlSession: URLSession = .shared) {
        fixedCredentials = credentials
        self.urlSession = urlSession
    }

    /// Request routes. The completion handler runs on the main queue.
    @discardableResult
    open func calculate(_ options: RouteOptions, completionHandler: @escaping RouteCompletionHandler) -> URLSessionDataTask {
        let creds = credentials
        let session = (options: options, credentials: creds)
        let request = urlRequest(for: options)
        let task = urlSession.dataTask(with: request) { data, response, error in
            let result = Self.parse(data: data, response: response, error: error, options: options)
            DispatchQueue.main.async { completionHandler(session, result) }
        }
        task.resume()
        return task
    }

    /// Async version.
    @available(iOS 15.0, macOS 12.0, *)
    open func calculate(_ options: RouteOptions) async throws -> RouteResponse {
        let (data, response) = try await urlSession.data(for: urlRequest(for: options))
        return try Self.parse(data: data, response: response, error: nil, options: options).get()
    }

    /// GET URL with the token, like Mapbox's `url(forCalculating:)`.
    open func url(forCalculating options: RouteOptions) -> URL {
        var comps = URLComponents(url: credentials.host.appendingPathComponent(options.path), resolvingAgainstBaseURL: false)!
        comps.queryItems = options.urlQueryItems + [URLQueryItem(name: "access_token", value: credentials.accessToken ?? "")]
        return comps.url!
    }

    open func urlRequest(for options: RouteOptions) -> URLRequest {
        let getURL = url(forCalculating: options)
        var request: URLRequest
        if getURL.absoluteString.count <= Self.maximumGETURLLength {
            request = URLRequest(url: getURL)
        } else {
            let base = credentials.host.appendingPathComponent("directions/v5/\(options.profileIdentifier.rawValue)")
            var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)!
            comps.queryItems = [URLQueryItem(name: "access_token", value: credentials.accessToken ?? "")]
            request = URLRequest(url: comps.url!)
            request.httpMethod = "POST"
            var form = URLComponents()
            form.queryItems = [URLQueryItem(name: "coordinates", value: options.coordinatesPath)] + options.urlQueryItems
            request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        request.setValue("MapstrixDirections/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        return request
    }

    static func parse(data: Data?, response: URLResponse?, error: Error?, options: RouteOptions) -> Result<RouteResponse, DirectionsError> {
        if let error { return .failure(.network(error.localizedDescription)) }
        guard let data else { return .failure(.noData) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        let parsed = try? RouteResponse.from(json: data, options: options)
        let message = parsed?.message ?? (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
        switch status {
        case 401: return .failure(.invalidAccessToken)
        case 429: return .failure(.rateLimited)
        case 200, 422:
            guard let parsed else { return .failure(.invalidResponse(String(data: data.prefix(200), encoding: .utf8) ?? "")) }
            if parsed.code != "Ok" { return .failure(.unableToRoute(code: parsed.code, message: parsed.message)) }
            return .success(parsed)
        default: return .failure(.server(statusCode: status, message: message))
        }
    }
}
