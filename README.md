<p align="center"><a href="https://mapstrix.com"><img src="docs/banner.png" alt="Mapstrix iOS SDK" width="100%"></a></p>

[![License](https://img.shields.io/badge/license-Apache--2.0-4b2fd0)](LICENSE)
[![iOS](https://img.shields.io/badge/iOS-15+-4b2fd0)](https://mapstrix.com/docs/ios)
[![Swift](https://img.shields.io/badge/Swift-5.9+-4b2fd0)](https://mapstrix.com/docs/ios)
[![SwiftPM](https://img.shields.io/badge/SwiftPM-supported-4b2fd0)](https://mapstrix.com/docs/ios)

The Mapstrix iOS SDK adds maps, directions and voice-guided turn-by-turn navigation to iOS apps in the United Kingdom. Its
public API follows the shape of the Mapbox iOS SDKs, so moving an existing app is mostly a change of imports.

**[Documentation](https://mapstrix.com/docs/ios)** · **[Quickstart](https://mapstrix.com/docs/quickstart)** · **[Get a free token](https://mapstrix.com/portal/login)** · **[Pricing](https://mapstrix.com/pricing)**

<p align="center"><img src="docs/navigation.gif" width="230" alt="Simulated drive in central London on iPhone: search, route choice, then turn-by-turn navigation"><br><sub>Simulated drive, sped up. Map data © OpenStreetMap contributors.</sub></p>

## Features

- Full-screen navigation with banners, voice, route line and arrival time
- Automatic rerouting, and guidance that continues with the screen locked
- Up to 100 points per route
- Light and dark vector maps, with map areas that can be saved offline
- Miles and yards by default, or metric
- Simulated drives for testing at your desk

## Install

In Xcode, choose **File → Add Package Dependencies…**, enter `https://github.com/Mapstrix/mapstrix-ios` and pick
**Up to Next Major Version** from `0.1.0`. Or in `Package.swift`:

```swift
.package(url: "https://github.com/Mapstrix/mapstrix-ios", from: "0.1.0")
```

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

Your app also needs a few `Info.plist` entries:

| Key | Why |
|---|---|
| `NSLocationWhenInUseUsageDescription` | Location permission |
| `UIBackgroundModes`: `audio` | Spoken instructions over other audio |
| `UIBackgroundModes`: `location` | Guidance with the screen locked or another app open |

Useful options: `Waypoint.separatesLegs = false` makes a pass-through point, `NavigationOptions(simulationMode: .always)`
simulates the drive, and `NavigationSettings.shared.distanceUnit` sets the units. The
[navigation guide](https://mapstrix.com/docs/ios/navigation) covers the rest.

## Libraries

| Product | Contents | Mapbox equivalent |
|---|---|---|
| `MapstrixDirections` | `Directions`, `RouteOptions`, `Waypoint`, `RouteResponse` / `Route` / `RouteLeg` / `RouteStep`, `VisualInstructionBanner`, `SpokenInstruction`, `Credentials` | MapboxDirections |
| `MapstrixCoreNavigation` | `MapstrixNavigationService` + `NavigationServiceDelegate`, `NavigationRouteOptions`, `RouteProgress`, `RouteTracker`, `RouteSimulator`, rerouting, `.routeController…` notifications | MapboxCoreNavigation |
| `MapstrixMaps` | `MapView` (`mapstrixMap`, `camera`, `gestures`, `location`), `CameraOptions`, `StyleURI` over unmodified MapLibre Native 6.31 | MapboxMaps |
| `MapstrixNavigation` | `NavigationViewController` + delegate, `NavigationOptions`, `NavigationMapView`, `ManeuverView`, `RouteVoiceController`, `NavigationSettings`, `DistanceFormatter` | MapboxNavigation |

`MapstrixNavigation` brings in the other three. Moving from Mapbox? See the [iOS migration guide](https://mapstrix.com/docs/migration/ios).

## Good to know

- **Coverage:** the United Kingdom only. Requests elsewhere return no route.
- **No live traffic:** routes use typical road speeds.
- **Attribution:** every map must show "© OpenStreetMap contributors". The SDK does this for you.
- **Not yet:** lane guidance, CarPlay and CocoaPods.

## Help and contributing

Found a bug or missing something? [Open an issue](../../issues/new/choose). For account questions, email
[support@mapstrix.com](mailto:support@mapstrix.com). Please report security problems
[privately](https://github.com/Mapstrix/.github/blob/main/SECURITY.md). Before you send a pull request, read the
[contributing guide](https://github.com/Mapstrix/.github/blob/main/CONTRIBUTING.md).

## Licence

[Apache-2.0](LICENSE). Maps are drawn by [MapLibre Native](https://github.com/maplibre/maplibre-native), used unmodified.
Mapbox is a trademark of Mapbox, Inc. Mapstrix is not affiliated with Mapbox.

## Build the SDK

```bash
swift test                                   # core tests on macOS (directions, tracker, service)
xcodebuild build -scheme MapstrixNavigation -destination 'generic/platform=iOS Simulator'
cd Example && cp Secrets.xcconfig.example Secrets.xcconfig && xcodegen generate   # then run in a simulator
```

The example requests a London route and starts simulated navigation. Launch it with the environment variable
`MAPSTRIX_DEVICE_LOCATION=1` to follow the device's location instead (on the simulator, play a route with
`xcrun simctl location <device> start ...`), for example to test background guidance. iOS 27 requires the scene lifecycle
(`UIApplicationSceneManifest`); the example uses a `SceneDelegate`.
