// swift-tools-version:5.9
import PackageDescription

// Mapstrix iOS SDK. Public API shaped like Mapbox's iOS SDKs (MapboxDirections, MapboxCoreNavigation,
// MapboxNavigation, MapboxMaps) so apps can migrate by changing imports. Our own code; MapLibre Native
// is used unmodified for rendering.
let iOSOnly = TargetDependencyCondition.when(platforms: [.iOS])

let package = Package(
    name: "Mapstrix",
    defaultLocalization: "en",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "MapstrixDirections", targets: ["MapstrixDirections"]),
        .library(name: "MapstrixCoreNavigation", targets: ["MapstrixCoreNavigation"]),
        .library(name: "MapstrixMaps", targets: ["MapstrixMaps"]),
        .library(name: "MapstrixNavigation", targets: ["MapstrixNavigation"]),
    ],
    dependencies: [
        .package(url: "https://github.com/maplibre/maplibre-gl-native-distribution", exact: "6.31.0"),
    ],
    targets: [
        .target(name: "MapstrixCommon"),
        .target(name: "MapstrixDirections", dependencies: ["MapstrixCommon"]),
        .target(name: "MapstrixCoreNavigation", dependencies: ["MapstrixDirections"]),
        .target(name: "MapstrixMaps", dependencies: [
            "MapstrixCommon",
            .product(name: "MapLibre", package: "maplibre-gl-native-distribution", condition: iOSOnly),
        ]),
        .target(name: "MapstrixNavigation", dependencies: ["MapstrixCoreNavigation", "MapstrixMaps"]),
        .testTarget(name: "MapstrixDirectionsTests", dependencies: ["MapstrixDirections"], resources: [.copy("Fixtures")]),
        .testTarget(name: "MapstrixCoreNavigationTests", dependencies: ["MapstrixCoreNavigation"], resources: [.copy("Fixtures")]),
        .testTarget(name: "MapstrixMapsTests", dependencies: ["MapstrixMaps"]),
    ]
)
