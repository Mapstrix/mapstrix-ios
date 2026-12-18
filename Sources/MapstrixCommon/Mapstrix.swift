import Foundation

/// Process-wide Mapstrix settings: `Mapstrix.configure(accessToken:)` at app start, or set `MapstrixAccessToken`
/// (and optionally `MapstrixBaseURL`) in Info.plist, as Mapbox reads `MBXAccessToken`.
public enum Mapstrix {
    public static let defaultBaseURL = URL(string: "https://api.mapstrix.com")!

    private static let lock = NSLock()
    private static var _accessToken: String?
    private static var _baseURL: URL?

    public static func configure(accessToken: String, baseURL: URL = defaultBaseURL) {
        lock.lock(); defer { lock.unlock() }
        _accessToken = accessToken
        _baseURL = baseURL
    }

    /// The configured token, else Info.plist `MapstrixAccessToken`.
    public static var accessToken: String? {
        lock.lock(); defer { lock.unlock() }
        if let t = _accessToken, !t.isEmpty { return t }
        return (Bundle.main.object(forInfoDictionaryKey: "MapstrixAccessToken") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The configured base URL, else Info.plist `MapstrixBaseURL`, else the Mapstrix API.
    public static var baseURL: URL {
        lock.lock(); defer { lock.unlock() }
        if let u = _baseURL { return u }
        if let s = Bundle.main.object(forInfoDictionaryKey: "MapstrixBaseURL") as? String, let u = URL(string: s) { return u }
        return defaultBaseURL
    }
}
