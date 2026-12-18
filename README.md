# Mapstrix iOS SDK

<p align="center"><img src="docs/navigation.gif" width="230" alt="Simulated drive in central London on iPhone: search, route choice, then turn-by-turn navigation"><br><sub>Simulated drive, sped up. Map data © OpenStreetMap contributors.</sub></p>

Swift package. The public API follows Mapbox's iOS SDKs, so migrating is mostly an import change:

| Product | Contents | Mapbox equivalent |
|---|---|---|
| `MapstrixDirections` | `Directions`, `RouteOptions`, `Waypoint`, `RouteResponse` / `Route` / `RouteLeg` / `RouteStep`, `VisualInstructionBanner`, `SpokenInstruction`, `Credentials` | MapboxDirections |
| `MapstrixCoreNavigation` | `MapstrixNavigationService` + `NavigationServiceDelegate`, `NavigationRouteOptions`, `RouteProgress`, `RouteTracker`, `RouteSimulator`, rerouting, `.routeController…` notifications | MapboxCoreNavigation |
| `MapstrixMaps` | `MapView` (`mapstrixMap`, `camera`, `gestures`, `location`), `CameraOptions`, `StyleURI` over unmodified MapLibre Native 6.31 | MapboxMaps |
| `MapstrixNavigation` | `NavigationViewController` + delegate, `NavigationOptions`, `NavigationMapView`, `ManeuverView`, `RouteVoiceController`, `NavigationSettings`, `DistanceFormatter` | MapboxNavigation |

iOS 15+, Swift 5.9+. Our own code; the navigation engine uses the same algorithm and test fixtures as the Android SDK.

## Use

```swift
import MapstrixNavigation

Mapstrix.configure(accessToken: "pk.…")   // or Info.plist MapstrixAccessToken (and optional MapstrixBaseURL)

let options = NavigationRouteOptions(coordinates: [origin, destination])
Directions.shared.calculate(options) { _, result in
    guard case .success(let response) = result else { return }
    let vc = NavigationViewController(for: response, routeIndex: 0, routeOptions: options)
    vc.delegate = self
    present(vc, animated: true)
}
```

`Waypoint.separatesLegs = false` makes a pass-through point. `NavigationOptions(simulationMode: .always)` drives the
route with simulated locations. Distances default to UK imperial (`NavigationSettings.shared.distanceUnit`).
Apps need `NSLocationWhenInUseUsageDescription`, and `UIBackgroundModes: audio` for voice prompts over other audio.
Add `location` to `UIBackgroundModes` for guidance with the screen locked or another app open: the SDK then keeps
location updates running in the background (When In Use permission is enough, iOS shows the blue location
indicator). `NavigationViewController` keeps the screen on while it is visible.

## Develop

```bash
swift test                                   # core tests on macOS (directions, tracker, service)
xcodebuild build -scheme MapstrixNavigation -destination 'generic/platform=iOS Simulator'
cd Example && cp Secrets.xcconfig.example Secrets.xcconfig && xcodegen generate   # then run in a simulator
```

The example requests a London route and starts simulated navigation. Launch it with the environment variable
`MAPSTRIX_DEVICE_LOCATION=1` to follow the device's location instead (on the simulator, play a route with
`xcrun simctl location <device> start ...`), for example to test background guidance. iOS 27 requires the scene lifecycle
(`UIApplicationSceneManifest`); the example uses a `SceneDelegate`.

Not yet: CarPlay, lane guidance, CocoaPods.
