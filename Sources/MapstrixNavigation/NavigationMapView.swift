#if canImport(UIKit) && canImport(MapLibre)
import MapLibre
import MapstrixCoreNavigation
import MapstrixMaps
import UIKit

/// Camera modes, like Mapbox's `NavigationCameraState`.
public enum NavigationCameraState { case idle, following, overview }

/// A map for navigation, like MapboxNavigation's `NavigationMapView`: draws routes (with the driven part
/// vanishing), moves the camera (follow / overview / idle) and shows a course puck.
open class NavigationMapView: UIView {
    public let mapView: MapView
    public var routeColor = UIColor(red: 0.16, green: 0.49, blue: 0.88, alpha: 1)
    public var routeCasingColor = UIColor(red: 0.10, green: 0.31, blue: 0.58, alpha: 1)
    public var alternativeRouteColor = UIColor(red: 0.61, green: 0.72, blue: 0.85, alpha: 1)

    public private(set) var cameraState: NavigationCameraState = .idle {
        didSet { if cameraState != oldValue { onCameraStateChange?(cameraState) } }
    }
    public var onCameraStateChange: ((NavigationCameraState) -> Void)?
    /// Screen insets the camera keeps clear (behind banners).
    public var viewportPadding: UIEdgeInsets = .zero

    private var primary: [CLLocationCoordinate2D] = []
    private var alternatives: [[CLLocationCoordinate2D]] = []
    private var stops: [CLLocationCoordinate2D] = []
    private var cursor = 0
    private var lastLocation: CLLocation?
    private var lastProgress: RouteProgress?

    public init(frame: CGRect, styleURI: StyleURI = .navigationDay) {
        mapView = MapView(frame: frame, mapInitOptions: MapInitOptions(cameraOptions: CameraOptions(center: CLLocationCoordinate2D(latitude: 54.0, longitude: -2.5), zoom: 5), styleURI: styleURI))
        super.init(frame: frame)
        mapView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mapView.frame = bounds
        addSubview(mapView)
        mapView.location.puckBearingEnabled = true
        mapView.location.overrideLocationProvider()
        mapView.location.showsPuck = true
        mapView.gestures.onMapMoveBegin { [weak self] in self?.cameraState = .idle }
        mapView.mapstrixMap.onStyleLoaded { [weak self] _ in self?.render(self?.remaining ?? []) }
    }

    public required init?(coder: NSCoder) { fatalError("use init(frame:)") }

    // MARK: Routes

    /// Draw `routes`: the first as the main route, the rest as alternatives.
    public func show(_ routes: [Route]) {
        primary = routes.first?.shape?.coordinates ?? []
        alternatives = routes.dropFirst().compactMap { $0.shape?.coordinates }
        stops = routes.first?.legs.compactMap { $0.steps.last?.maneuverLocation } ?? []
        cursor = 0
        render(primary)
    }

    public func removeRoutes() { show([]) }

    private var remaining: [CLLocationCoordinate2D] = []

    /// Trim the main route to start at `location` (the snapped location).
    public func updateRouteLine(with location: CLLocation) {
        guard primary.count >= 2 else { return }
        let from = max(cursor - 2, 0), to = min(cursor + 200, primary.count - 1)
        guard let near = LineString(Array(primary[from...to])).closestCoordinate(to: location.coordinate), near.distanceFromLine <= 50 else { return }
        cursor = from + near.index
        render([near.coordinate] + primary[(cursor + 1)...])
    }

    private func render(_ remaining: [CLLocationCoordinate2D]) {
        self.remaining = remaining
        guard let style = mapView.mapstrixMap.style else { return }
        ensureLayers(style)
        (style.source(withIdentifier: Self.altSource) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: alternatives.filter { $0.count >= 2 }.map(Self.polyline))
        (style.source(withIdentifier: Self.primarySource) as? MLNShapeSource)?.shape = remaining.count >= 2 ? Self.polyline(remaining) : MLNShapeCollectionFeature(shapes: [])
        (style.source(withIdentifier: Self.stopsSource) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: stops.map { c in
            let f = MLNPointFeature(); f.coordinate = c; return f
        })
    }

    private static func polyline(_ coords: [CLLocationCoordinate2D]) -> MLNPolylineFeature {
        var c = coords
        return MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
    }

    private func ensureLayers(_ style: MLNStyle) {
        guard style.source(withIdentifier: Self.primarySource) == nil else { return }
        let alt = MLNShapeSource(identifier: Self.altSource, shape: nil)
        let main = MLNShapeSource(identifier: Self.primarySource, shape: nil)
        let stopsSrc = MLNShapeSource(identifier: Self.stopsSource, shape: nil)
        [alt, main, stopsSrc].forEach(style.addSource)
        func width(_ base: Double) -> NSExpression {
            NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'exponential', 1.5, %@)",
                         [10: base * 0.4, 14: base, 18: base * 2.5])
        }
        func line(_ id: String, _ src: MLNSource, _ color: UIColor, _ w: Double) -> MLNLineStyleLayer {
            let l = MLNLineStyleLayer(identifier: id, source: src)
            l.lineColor = NSExpression(forConstantValue: color)
            l.lineWidth = width(w)
            l.lineCap = NSExpression(forConstantValue: "round")
            l.lineJoin = NSExpression(forConstantValue: "round")
            return l
        }
        let stopsLayer = MLNCircleStyleLayer(identifier: Self.stopsSource, source: stopsSrc)
        stopsLayer.circleColor = NSExpression(forConstantValue: UIColor.white)
        stopsLayer.circleRadius = NSExpression(forConstantValue: 6)
        stopsLayer.circleStrokeColor = NSExpression(forConstantValue: routeCasingColor)
        stopsLayer.circleStrokeWidth = NSExpression(forConstantValue: 3)
        let layers: [MLNStyleLayer] = [line(Self.altSource, alt, alternativeRouteColor, 6), line(Self.casingLayer, main, routeCasingColor, 9),
                                       line(Self.primarySource, main, routeColor, 6), stopsLayer]
        // Below the first label layer, so street names stay readable.
        if let firstSymbol = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
            layers.forEach { style.insertLayer($0, below: firstSymbol) }
        } else {
            layers.forEach(style.addLayer)
        }
    }

    static let primarySource = "mapstrix-route-primary"
    static let casingLayer = "mapstrix-route-primary-casing"
    static let altSource = "mapstrix-route-alternatives"
    static let stopsSource = "mapstrix-route-stops"

    // MARK: Camera

    /// Feed every location update (snapped) and progress.
    public func update(location: CLLocation, progress: RouteProgress?) {
        lastLocation = location
        if let progress { lastProgress = progress }
        mapView.location.update(location)
        updateRouteLine(with: location)
        if cameraState == .following { follow(location, duration: 0.95) }
    }

    /// Leave the camera where it is until `followUser()` or `showOverview()`.
    public func stopFollowing() { cameraState = .idle }

    /// Change the map style, for example at night. Routes stay on the map.
    public func setStyle(_ styleURI: StyleURI) {
        guard styleURI.rawValue != mapView.mapstrixMap.styleURI?.rawValue else { return }
        mapView.mapstrixMap.loadStyle(styleURI) { [weak self] _ in self?.render(self?.remaining ?? []) }
    }

    public func followUser() {
        cameraState = .following
        if let lastLocation { follow(lastLocation, duration: 0.6) }
    }

    public func showOverview() {
        cameraState = .overview
        var coords: [CLLocationCoordinate2D] = lastLocation.map { [$0.coordinate] } ?? []
        coords += remaining.isEmpty ? primary : remaining
        guard !coords.isEmpty else { return }
        let pad = UIEdgeInsets(top: viewportPadding.top + 60, left: viewportPadding.left + 60, bottom: viewportPadding.bottom + 60, right: viewportPadding.right + 60)
        var camera = mapView.mapstrixMap.camera(for: coords, padding: pad)
        camera.padding = .zero
        mapView.camera.ease(to: camera, duration: 0.8)
    }

    private func follow(_ location: CLLocation, duration: TimeInterval) {
        let step = lastProgress?.currentLegProgress.currentStepProgress.distanceRemaining
        let speed = max(location.speed, 0)
        let zoom: Double = (step.map { $0 < 150 } ?? false) ? 17.5 : speed > 25 ? 15 : speed > 15 ? 15.8 : 16.5
        // Puck about two thirds down the free area.
        let h = bounds.height
        let pad = UIEdgeInsets(top: viewportPadding.top + h * 0.35, left: viewportPadding.left, bottom: viewportPadding.bottom, right: viewportPadding.right)
        mapView.camera.ease(to: CameraOptions(center: location.coordinate, padding: pad, zoom: zoom, bearing: location.course >= 0 ? location.course : nil, pitch: 45),
                            duration: duration, curve: .linear)
    }
}
#endif
