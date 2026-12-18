import Foundation
import MapstrixCommon

/// A map style, like MapboxMaps' `StyleURI`. `mapstrix://styles/{owner}/{id}` resolves against
/// `Mapstrix.baseURL` with the access token, and so does `mapbox://styles/{owner}/{id}` (the API maps Mapbox
/// style ids such as `streets-v12` to Mapstrix styles). Any http(s) style URL is used as is.
public struct StyleURI: RawRepresentable, Hashable {
    public let rawValue: String
    public init?(rawValue: String) { self.rawValue = rawValue }
    public init?(url: URL) { rawValue = url.absoluteString }

    public static let light = StyleURI(rawValue: "mapstrix://styles/mapstrix/mapstrix-light")!
    public static let dark = StyleURI(rawValue: "mapstrix://styles/mapstrix/mapstrix-dark")!
    /// Mapbox names, for easy migration. Mapstrix has one road style per theme.
    public static let standard = light
    public static let streets = light
    public static let navigationDay = light
    public static let navigationNight = dark

    /// The URL MapLibre loads.
    public var resolvedURL: URL? {
        guard let prefix = ["mapstrix://styles/", "mapbox://styles/"].first(where: rawValue.hasPrefix) else { return URL(string: rawValue) }
        var comps = URLComponents(url: Mapstrix.baseURL.appendingPathComponent("styles/v1/" + rawValue.dropFirst(prefix.count)), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "access_token", value: Mapstrix.accessToken ?? "")]
        return comps.url
    }
}
