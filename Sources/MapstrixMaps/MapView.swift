#if canImport(UIKit) && canImport(MapLibre)
import MapLibre
import MapstrixCommon
import UIKit

/// Options for creating a `MapView`, like MapboxMaps' `MapInitOptions`.
public struct MapInitOptions {
    public var cameraOptions: CameraOptions?
    public var styleURI: StyleURI?
    public init(cameraOptions: CameraOptions? = nil, styleURI: StyleURI? = .standard) {
        self.cameraOptions = cameraOptions
        self.styleURI = styleURI
    }
}

/// A map, shaped like MapboxMaps' `MapView`: `mapView.mapstrixMap` (style and camera), `mapView.camera`
/// (animations), `mapView.gestures`, `mapView.location` (the puck). Renders with MapLibre Native.
open class MapView: UIView {
    /// The underlying MapLibre view, for anything this API does not cover.
    public let mapLibreView: MLNMapView
    public private(set) lazy var mapstrixMap = MapstrixMap(mapView: self)
    public private(set) lazy var camera = CameraAnimationsManager(mapView: self)
    public let gestures = GestureManager()
    public private(set) lazy var location = LocationManager(mapView: self)

    private let bridge = DelegateBridge()

    public init(frame: CGRect, mapInitOptions: MapInitOptions = MapInitOptions()) {
        mapLibreView = MLNMapView(frame: frame)
        super.init(frame: frame)
        mapLibreView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mapLibreView.frame = bounds
        mapLibreView.logoView.isHidden = true
        mapLibreView.attributionButton.isHidden = false
        mapLibreView.compassView.compassVisibility = .hidden
        bridge.owner = self
        mapLibreView.delegate = bridge
        addSubview(mapLibreView)
        if let camera = mapInitOptions.cameraOptions { mapstrixMap.setCamera(to: camera) }
        if let style = mapInitOptions.styleURI { mapstrixMap.loadStyle(style) }
    }

    public convenience override init(frame: CGRect) { self.init(frame: frame, mapInitOptions: MapInitOptions()) }

    public required init?(coder: NSCoder) { fatalError("use init(frame:mapInitOptions:)") }

    /// Extra MLNMapViewDelegate callbacks (the MapView keeps the real delegate).
    public weak var mapLibreDelegate: MLNMapViewDelegate?

    final class DelegateBridge: NSObject, MLNMapViewDelegate {
        weak var owner: MapView?

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            owner?.mapstrixMap.styleDidLoad(style)
            owner?.mapLibreDelegate?.mapView?(mapView, didFinishLoading: style)
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            let gesture: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt]
            if !reason.intersection(gesture).isEmpty { owner?.gestures.notifyMoveBegin() }
            owner?.mapLibreDelegate?.mapView?(mapView, regionWillChangeWith: reason, animated: animated)
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            owner?.mapLibreDelegate?.mapView?(mapView, regionDidChangeWith: reason, animated: animated)
        }

        func mapViewRegionIsChanging(_ mapView: MLNMapView) {
            owner?.mapLibreDelegate?.mapViewRegionIsChanging?(mapView)
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
            owner?.mapLibreDelegate?.mapViewDidFailLoadingMap?(mapView, withError: error)
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            if annotation is MLNUserLocation, let owner, owner.location.puckBearingEnabled { return CoursePuckView() }
            return owner?.mapLibreDelegate?.mapView?(mapView, viewFor: annotation)
        }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            owner?.mapLibreDelegate?.mapView?(mapView, didSelect: annotation)
        }
    }
}

/// Style and camera of a `MapView`, like MapboxMaps' `MapboxMap`.
public final class MapstrixMap {
    private unowned let mapView: MapView
    private var styleCallbacks: [(MLNStyle) -> Void] = []
    public private(set) var styleURI: StyleURI?

    init(mapView: MapView) { self.mapView = mapView }

    public func loadStyle(_ styleURI: StyleURI, completion: ((MLNStyle) -> Void)? = nil) {
        self.styleURI = styleURI
        if let completion { styleCallbacks.append(completion) }
        mapView.mapLibreView.styleURL = styleURI.resolvedURL
    }

    /// The loaded MapLibre style, if any.
    public var style: MLNStyle? { mapView.mapLibreView.style }

    /// Run `block` with the style now if loaded, else once it loads.
    public func onStyleLoaded(_ block: @escaping (MLNStyle) -> Void) {
        if let style = mapView.mapLibreView.style { block(style) } else { styleCallbacks.append(block) }
    }

    func styleDidLoad(_ style: MLNStyle) {
        let callbacks = styleCallbacks
        styleCallbacks = []
        callbacks.forEach { $0(style) }
        mapView.location.styleDidLoad()
    }

    public var cameraState: CameraState {
        let v = mapView.mapLibreView
        return CameraState(center: v.centerCoordinate, zoom: v.zoomLevel, bearing: v.direction, pitch: Double(v.camera.pitch))
    }

    public func setCamera(to options: CameraOptions) {
        mapView.camera.ease(to: options, duration: 0)
    }

    /// A camera that fits `coordinates` inside `padding`, like `camera(for:padding:bearing:pitch:)`.
    public func camera(for coordinates: [CLLocationCoordinate2D], padding: UIEdgeInsets, bearing: Double = 0, pitch: Double = 0) -> CameraOptions {
        let v = mapView.mapLibreView
        guard !coordinates.isEmpty else { return CameraOptions() }
        var coords = coordinates
        let line = MLNPolyline(coordinates: &coords, count: UInt(coords.count))
        let cam = v.cameraThatFitsShape(line, direction: bearing, edgePadding: padding)
        let zoom = MLNZoomLevelForAltitude(cam.altitude, CGFloat(pitch), cam.centerCoordinate.latitude, v.bounds.size)
        return CameraOptions(center: cam.centerCoordinate, zoom: zoom, bearing: bearing, pitch: pitch)
    }

    /// Keep the camera inside these bounds (for example `CoordinateBounds.unitedKingdom`).
    public func setCameraBounds(southwest: CLLocationCoordinate2D, northeast: CLLocationCoordinate2D) {
        mapView.mapLibreView.maximumScreenBounds = MLNCoordinateBounds(sw: southwest, ne: northeast)
    }
}

/// Camera animations, like MapboxMaps' `CameraAnimationsManager`.
public final class CameraAnimationsManager {
    private unowned let mapView: MapView
    init(mapView: MapView) { self.mapView = mapView }

    public func ease(to options: CameraOptions, duration: TimeInterval, curve: CAMediaTimingFunctionName = .easeInEaseOut, completion: ((Bool) -> Void)? = nil) {
        let v = mapView.mapLibreView
        let center = options.center ?? v.centerCoordinate
        let pitch = CGFloat(options.pitch ?? Double(v.camera.pitch))
        let zoom = options.zoom ?? v.zoomLevel
        let size = v.bounds.size.width > 0 ? v.bounds.size : CGSize(width: 390, height: 844)
        let altitude = MLNAltitudeForZoomLevel(zoom, pitch, center.latitude, size)
        let cam = MLNMapCamera(lookingAtCenter: center, altitude: altitude, pitch: pitch, heading: options.bearing ?? v.direction)
        let padding = options.padding ?? .zero
        if duration <= 0 {
            v.setCamera(cam, withDuration: 0, animationTimingFunction: nil, edgePadding: padding, completionHandler: { completion?(true) })
        } else {
            v.setCamera(cam, withDuration: duration, animationTimingFunction: CAMediaTimingFunction(name: curve), edgePadding: padding, completionHandler: { completion?(true) })
        }
    }

    public func fly(to options: CameraOptions, duration: TimeInterval? = nil, completion: ((Bool) -> Void)? = nil) {
        let v = mapView.mapLibreView
        let center = options.center ?? v.centerCoordinate
        let pitch = CGFloat(options.pitch ?? Double(v.camera.pitch))
        let altitude = MLNAltitudeForZoomLevel(options.zoom ?? v.zoomLevel, pitch, center.latitude, v.bounds.size)
        let cam = MLNMapCamera(lookingAtCenter: center, altitude: altitude, pitch: pitch, heading: options.bearing ?? v.direction)
        v.fly(to: cam, edgePadding: options.padding ?? .zero, withDuration: duration ?? -1, completionHandler: { completion?(true) })
    }
}

/// Gesture callbacks, like MapboxMaps' `GestureManager`.
public final class GestureManager {
    private var moveBegin: [() -> Void] = []
    /// Called when the user starts panning, zooming, rotating or tilting the map.
    public func onMapMoveBegin(_ block: @escaping () -> Void) { moveBegin.append(block) }
    func notifyMoveBegin() { moveBegin.forEach { $0() } }
}

/// The user location puck, like MapboxMaps' `LocationManager`. By default the puck follows the device;
/// navigation feeds it snapped locations with `override(with:)`.
public final class LocationManager {
    private unowned let mapView: MapView
    private let provided = ProvidedLocationManager()
    public private(set) var isOverridden = false
    /// Show a course arrow instead of MapLibre's dot.
    public var puckBearingEnabled = false

    init(mapView: MapView) { self.mapView = mapView }

    /// Show or hide the puck.
    public var showsPuck: Bool {
        get { mapView.mapLibreView.showsUserLocation }
        set { mapView.mapLibreView.showsUserLocation = newValue }
    }

    /// Drive the puck from `update(_:)` calls instead of the device.
    public func overrideLocationProvider() {
        guard !isOverridden else { return }
        isOverridden = true
        mapView.mapLibreView.locationManager = provided
    }

    /// Move the puck (after `overrideLocationProvider()`).
    public func update(_ location: CLLocation) {
        provided.push(location)
    }

    /// The puck's latest location.
    public var latestLocation: CLLocation? { mapView.mapLibreView.userLocation?.location }

    func styleDidLoad() {}
}

/// An MLNLocationManager fed by the SDK.
final class ProvidedLocationManager: NSObject, MLNLocationManager {
    weak var delegate: MLNLocationManagerDelegate?
    var authorizationStatus: CLAuthorizationStatus { .authorizedWhenInUse }
    var headingOrientation: CLDeviceOrientation = .portrait
    private var last: CLLocation?
    func requestAlwaysAuthorization() {}
    func requestWhenInUseAuthorization() {}
    func startUpdatingLocation() { if let last { delegate?.locationManager(self, didUpdate: [last]) } }
    func stopUpdatingLocation() {}
    func startUpdatingHeading() {}
    func stopUpdatingHeading() {}
    func dismissHeadingCalibrationDisplay() {}
    func push(_ location: CLLocation) {
        last = location
        delegate?.locationManager(self, didUpdate: [location])
    }
}

/// Navigation puck: a white disc with a blue arrow pointing along the course, tilted with the map.
final class CoursePuckView: MLNUserLocationAnnotationView {
    /// Disc and arrow share one flat container that takes the camera tilt. As sibling layers under a 3D
    /// `sublayerTransform` they sit in the same plane, and iOS 27 depth-sorts the disc over the arrow.
    private let puck = CALayer()
    private let disc = CAShapeLayer()
    private let arrow = CAShapeLayer()
    private let size: CGFloat = 46

    override init(annotation: MLNAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        setup()
    }

    convenience init() { self.init(annotation: nil, reuseIdentifier: "mapstrix-course-puck") }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        frame = CGRect(x: 0, y: 0, width: size, height: size)
        disc.path = UIBezierPath(ovalIn: bounds).cgPath
        disc.fillColor = UIColor.white.cgColor
        disc.shadowColor = UIColor.black.cgColor
        disc.shadowOpacity = 0.3
        disc.shadowRadius = 4
        disc.shadowOffset = .zero
        let a = UIBezierPath()
        a.move(to: CGPoint(x: size / 2, y: size * 0.2))
        a.addLine(to: CGPoint(x: size * 0.74, y: size * 0.74))
        a.addLine(to: CGPoint(x: size / 2, y: size * 0.62))
        a.addLine(to: CGPoint(x: size * 0.26, y: size * 0.74))
        a.close()
        arrow.path = a.cgPath
        arrow.fillColor = UIColor(red: 0.16, green: 0.49, blue: 0.88, alpha: 1).cgColor
        arrow.frame = bounds
        puck.frame = bounds
        puck.addSublayer(disc)
        puck.addSublayer(arrow)
        layer.addSublayer(puck)
    }

    override func update() {
        guard let mapView, let location = userLocation?.location else { return }
        let course = location.course >= 0 ? location.course : 0
        let angle = CGFloat((course - mapView.direction) * .pi / 180)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var t = CATransform3DIdentity
        t.m34 = -1 / 1000
        t = CATransform3DRotate(t, mapView.camera.pitch * .pi / 180, 1, 0, 0)
        puck.transform = t
        arrow.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        CATransaction.commit()
    }
}
#endif
