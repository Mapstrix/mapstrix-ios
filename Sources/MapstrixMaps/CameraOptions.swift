import CoreLocation
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Where the camera should be, like MapboxMaps' `CameraOptions`. Nil fields keep their current value.
public struct CameraOptions: Equatable {
    public var center: CLLocationCoordinate2D?
    #if canImport(UIKit)
    public var padding: UIEdgeInsets?
    #endif
    public var zoom: Double?
    /// Degrees clockwise from north.
    public var bearing: CLLocationDirection?
    /// Degrees from straight down.
    public var pitch: Double?

    #if canImport(UIKit)
    public init(center: CLLocationCoordinate2D? = nil, padding: UIEdgeInsets? = nil, zoom: Double? = nil, bearing: CLLocationDirection? = nil, pitch: Double? = nil) {
        self.center = center; self.padding = padding; self.zoom = zoom; self.bearing = bearing; self.pitch = pitch
    }
    #else
    public init(center: CLLocationCoordinate2D? = nil, zoom: Double? = nil, bearing: CLLocationDirection? = nil, pitch: Double? = nil) {
        self.center = center; self.zoom = zoom; self.bearing = bearing; self.pitch = pitch
    }
    #endif

    public static func == (l: CameraOptions, r: CameraOptions) -> Bool {
        l.center?.latitude == r.center?.latitude && l.center?.longitude == r.center?.longitude && l.zoom == r.zoom && l.bearing == r.bearing && l.pitch == r.pitch
    }
}

/// The camera now, like MapboxMaps' `CameraState`.
public struct CameraState {
    public let center: CLLocationCoordinate2D
    public let zoom: Double
    public let bearing: CLLocationDirection
    public let pitch: Double
}

/// The UK, for `MapView.mapstrixMap.setCameraBounds` and initial cameras.
public enum CoordinateBounds {
    public static let unitedKingdom = (southwest: CLLocationCoordinate2D(latitude: 49.8, longitude: -8.7),
                                       northeast: CLLocationCoordinate2D(latitude: 60.95, longitude: 1.9))
}
