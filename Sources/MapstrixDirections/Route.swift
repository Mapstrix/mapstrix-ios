import Foundation

// Directions v5 response models. Names follow MapboxDirections for iOS (`Route`, `RouteLeg`, `RouteStep`,
// `VisualInstructionBanner`, `SpokenInstruction`) so migrating code is mostly an import change.

public enum ManeuverType: String, Codable {
    case depart, turn, `continue`, arrive, merge
    case passNameChange = "new name"
    case takeOnRamp = "on ramp"
    case takeOffRamp = "off ramp"
    case reachFork = "fork"
    case reachEnd = "end of road"
    case useLane = "use lane"
    case takeRoundabout = "roundabout"
    case takeRotary = "rotary"
    case turnAtRoundabout = "roundabout turn"
    case exitRoundabout = "exit roundabout"
    case exitRotary = "exit rotary"
    case heedWarning = "notification"
}

public enum ManeuverDirection: String, Codable {
    case sharpRight = "sharp right"
    case right
    case slightRight = "slight right"
    case straightAhead = "straight"
    case slightLeft = "slight left"
    case left
    case sharpLeft = "sharp left"
    case uTurn = "uturn"
}

public enum DrivingSide: String, Codable { case left, right }

/// The whole Directions answer, like MapboxDirections' `RouteResponse`.
public final class RouteResponse: Decodable {
    /// `Ok`, or `NoRoute`, `NoSegment`, `InvalidInput`, …
    public let code: String
    public let message: String?
    public let routes: [Route]?
    public let waypoints: [Waypoint]?
    public let identifier: String?
    /// The options that produced this response (set by `Directions.calculate`).
    public internal(set) var options: RouteOptions?

    enum CodingKeys: String, CodingKey { case code, message, routes, waypoints, identifier = "uuid" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        message = try c.decodeIfPresent(String.self, forKey: .message)
        routes = try c.decodeIfPresent([Route].self, forKey: .routes)
        waypoints = try c.decodeIfPresent([Waypoint].self, forKey: .waypoints)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier)
    }

    /// Parse a Directions JSON body; links routes to `options` so shapes decode with the right precision.
    public static func from(json: Data, options: RouteOptions? = nil) throws -> RouteResponse {
        let r = try JSONDecoder().decode(RouteResponse.self, from: json)
        r.attach(options)
        return r
    }

    func attach(_ options: RouteOptions?) {
        self.options = options
        let precision = options?.shapeFormat.precision ?? 6
        let legWaypoints: [Waypoint]? = waypoints
        for (i, route) in (routes ?? []).enumerated() {
            route.routeIndex = i
            route.resolve(precision: precision)
            if let w = legWaypoints, w.count == route.legs.count + 1 {
                for (l, leg) in route.legs.enumerated() { leg.source = w[l]; leg.destination = w[l + 1] }
            }
        }
    }
}

public final class Route: Decodable {
    public let distance: LocationDistance
    public let expectedTravelTime: TimeInterval
    public let legs: [RouteLeg]
    public let speechLocale: Locale?
    public let weight: Double?
    let encodedShape: String?
    /// The whole route's line (overview geometry).
    public private(set) var shape: LineString?
    /// Position in `RouteResponse.routes`.
    public internal(set) var routeIndex: Int = 0

    enum CodingKeys: String, CodingKey { case distance, duration, legs, voiceLocale, weight, geometry }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distance = try c.decode(Double.self, forKey: .distance)
        expectedTravelTime = try c.decode(Double.self, forKey: .duration)
        legs = try c.decodeIfPresent([RouteLeg].self, forKey: .legs) ?? []
        speechLocale = try c.decodeIfPresent(String.self, forKey: .voiceLocale).map(Locale.init(identifier:))
        weight = try c.decodeIfPresent(Double.self, forKey: .weight)
        encodedShape = try c.decodeIfPresent(String.self, forKey: .geometry)
    }

    func resolve(precision: Int) {
        shape = encodedShape.flatMap { try? LineString(encodedPolyline: $0, precision: precision) }
        for leg in legs { leg.resolve(precision: precision) }
    }
}

/// A pass-through point inside a leg (requests with `waypoints=`).
public struct SilentWaypoint: Decodable, Equatable {
    /// Index into the request's coordinates.
    public let waypointIndex: Int
    /// Metres from the start of the leg.
    public let distanceFromStart: LocationDistance
    public let shapeCoordinateIndex: Int

    enum CodingKeys: String, CodingKey {
        case waypointIndex = "waypoint_index", distanceFromStart = "distance_from_start", shapeCoordinateIndex = "geometry_index"
    }
}

/// Something on the road ahead, like MapboxDirections' `Incident`. Mapstrix reports road closures only.
public struct Incident: Decodable, Equatable {
    public let identifier: String
    /// `road_closure`.
    public let kind: String
    public let description: String
    public let longDescription: String?
    public let affectedRoadNames: [String]?
    /// True when traffic can't pass.
    public let roadIsClosed: Bool?
    /// Where it is on the leg: indices into the leg's `shape`.
    public let shapeIndexRange: ClosedRange<Int>

    enum CodingKeys: String, CodingKey {
        case identifier = "id", kind = "type", description, longDescription = "long_description", affectedRoadNames = "affected_road_names"
        case roadIsClosed = "closed", start = "geometry_index_start", end = "geometry_index_end"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try c.decode(String.self, forKey: .identifier)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        longDescription = try c.decodeIfPresent(String.self, forKey: .longDescription)
        affectedRoadNames = try c.decodeIfPresent([String].self, forKey: .affectedRoadNames)
        roadIsClosed = try c.decodeIfPresent(Bool.self, forKey: .roadIsClosed)
        let start = try c.decode(Int.self, forKey: .start)
        shapeIndexRange = max(start, 0)...max(try c.decode(Int.self, forKey: .end), start, 0)
    }
}

/// `annotation.maxspeed`: a limit, `unknown` or `none`.
private struct SegmentSpeedLimit: Decodable {
    let speed: Double?
    let unit: String?
    let none: Bool?

    var measurement: Measurement<UnitSpeed>? {
        if none == true { return Measurement(value: .infinity, unit: .kilometersPerHour) }
        guard let speed else { return nil }
        return Measurement(value: speed, unit: unit == "mph" ? .milesPerHour : .kilometersPerHour)
    }
}

private struct Annotation: Decodable { let maxspeed: [SegmentSpeedLimit]? }

public final class RouteLeg: Decodable {
    public let distance: LocationDistance
    public let expectedTravelTime: TimeInterval
    public let name: String
    public let steps: [RouteStep]
    public let viaWaypoints: [SilentWaypoint]?
    /// Known road closures on the leg, in route order. Drivers must still follow signs: not every closure is known.
    public let incidents: [Incident]?
    /// The speed limit of each segment of the leg's `shape`, in the units on the signs (requests with `attributeOptions`). Nil where
    /// it is not known, infinite where there is none. From map data, which can be missing or out of date: signs always come first.
    public let segmentMaximumSpeedLimits: [Measurement<UnitSpeed>?]?
    public internal(set) var source: Waypoint?
    public internal(set) var destination: Waypoint?

    enum CodingKeys: String, CodingKey { case distance, duration, summary, steps, incidents, annotation, via = "via_waypoints" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distance = try c.decode(Double.self, forKey: .distance)
        expectedTravelTime = try c.decode(Double.self, forKey: .duration)
        name = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        steps = try c.decodeIfPresent([RouteStep].self, forKey: .steps) ?? []
        viaWaypoints = try c.decodeIfPresent([SilentWaypoint].self, forKey: .via)
        // A closure we can't read must not cost the driver the route.
        incidents = try? c.decodeIfPresent([Incident].self, forKey: .incidents)
        segmentMaximumSpeedLimits = (try? c.decodeIfPresent(Annotation.self, forKey: .annotation))?.maxspeed?.map(\.measurement)
    }

    func resolve(precision: Int) { for s in steps { s.resolve(precision: precision) } }

    /// The leg's line, from its steps.
    public var shape: LineString {
        var coords: [LocationCoordinate2D] = []
        for s in steps { coords += (coords.isEmpty ? s.shape?.coordinates : s.shape?.coordinates.dropFirst().map { $0 }) ?? [] }
        return LineString(coords)
    }
}

public final class RouteStep: Decodable {
    public let distance: LocationDistance
    public let expectedTravelTime: TimeInterval
    public let names: [String]?
    public let codes: [String]?
    public let destinations: [String]?
    public let rotaryName: String?
    public let exitCodes: [String]?
    public let drivingSide: DrivingSide
    public let transportType: String
    public let maneuverType: ManeuverType
    public let maneuverDirection: ManeuverDirection?
    public let maneuverLocation: LocationCoordinate2D
    public let initialHeading: LocationDirection?
    public let finalHeading: LocationDirection?
    /// Roundabout exit number.
    public let exitIndex: Int?
    public let instructions: String
    public let instructionsDisplayedAlongStep: [VisualInstructionBanner]?
    public let instructionsSpokenAlongStep: [SpokenInstruction]?
    let encodedShape: String?
    public private(set) var shape: LineString?

    enum CodingKeys: String, CodingKey {
        case distance, duration, name, ref, destinations, exits, mode, maneuver, geometry
        case drivingSide = "driving_side", rotaryName = "rotary_name"
        case banners = "bannerInstructions", voice = "voiceInstructions"
    }

    enum ManeuverKeys: String, CodingKey {
        case type, modifier, location, instruction, exit
        case bearingBefore = "bearing_before", bearingAfter = "bearing_after"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distance = try c.decode(Double.self, forKey: .distance)
        expectedTravelTime = try c.decode(Double.self, forKey: .duration)
        names = try c.decodeIfPresent(String.self, forKey: .name).flatMap { $0.isEmpty ? nil : $0.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) } }
        codes = try c.decodeIfPresent(String.self, forKey: .ref).flatMap { $0.isEmpty ? nil : $0.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) } }
        destinations = try c.decodeIfPresent(String.self, forKey: .destinations).map { [$0] }
        exitCodes = try c.decodeIfPresent(String.self, forKey: .exits).map { $0.components(separatedBy: ";") }
        rotaryName = try c.decodeIfPresent(String.self, forKey: .rotaryName)
        drivingSide = try c.decodeIfPresent(String.self, forKey: .drivingSide).flatMap(DrivingSide.init(rawValue:)) ?? .right
        transportType = try c.decodeIfPresent(String.self, forKey: .mode) ?? "driving"
        encodedShape = try c.decodeIfPresent(String.self, forKey: .geometry)
        let m = try c.nestedContainer(keyedBy: ManeuverKeys.self, forKey: .maneuver)
        maneuverType = try m.decodeIfPresent(String.self, forKey: .type).flatMap(ManeuverType.init(rawValue:)) ?? .turn
        maneuverDirection = try m.decodeIfPresent(String.self, forKey: .modifier).flatMap(ManeuverDirection.init(rawValue:))
        let ll = try m.decode([Double].self, forKey: .location)
        maneuverLocation = LocationCoordinate2D(latitude: ll[1], longitude: ll[0])
        initialHeading = try m.decodeIfPresent(Double.self, forKey: .bearingBefore)
        finalHeading = try m.decodeIfPresent(Double.self, forKey: .bearingAfter)
        exitIndex = try m.decodeIfPresent(Int.self, forKey: .exit)
        instructions = try m.decodeIfPresent(String.self, forKey: .instruction) ?? ""
        instructionsDisplayedAlongStep = try c.decodeIfPresent([VisualInstructionBanner].self, forKey: .banners)
        instructionsSpokenAlongStep = try c.decodeIfPresent([SpokenInstruction].self, forKey: .voice)
    }

    func resolve(precision: Int) {
        shape = encodedShape.flatMap { try? LineString(encodedPolyline: $0, precision: precision) }
    }
}

/// A banner to show from `distanceAlongStep` metres before the end of its step.
public final class VisualInstructionBanner: Decodable, Equatable {
    public let distanceAlongStep: LocationDistance
    public let primaryInstruction: VisualInstruction
    public let secondaryInstruction: VisualInstruction?
    /// Lanes or the next maneuver (`sub`).
    public let tertiaryInstruction: VisualInstruction?
    public let drivingSide: DrivingSide

    enum CodingKeys: String, CodingKey { case distanceAlongGeometry, primary, secondary, sub }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distanceAlongStep = try c.decode(Double.self, forKey: .distanceAlongGeometry)
        primaryInstruction = try c.decode(VisualInstruction.self, forKey: .primary)
        secondaryInstruction = try c.decodeIfPresent(VisualInstruction.self, forKey: .secondary)
        tertiaryInstruction = try c.decodeIfPresent(VisualInstruction.self, forKey: .sub)
        drivingSide = primaryInstruction.drivingSide ?? .right
    }

    public static func == (l: VisualInstructionBanner, r: VisualInstructionBanner) -> Bool { l === r }
}

public final class VisualInstruction: Decodable {
    public let text: String?
    public let maneuverType: ManeuverType?
    public let maneuverDirection: ManeuverDirection?
    /// Roundabouts: degrees travelled around the circle.
    public let finalHeading: LocationDirection?
    public let drivingSide: DrivingSide?
    public let components: [Component]

    public struct Component: Decodable {
        /// `text`, `icon`, `delimiter`, `exit`, `exit-number`, `lane`, …
        public let type: String
        public let text: String
        public let abbreviation: String?
        public let directions: [String]?
        public let isActive: Bool?

        enum CodingKeys: String, CodingKey { case type, text, abbreviation = "abbr", directions, isActive = "active" }
    }

    enum CodingKeys: String, CodingKey { case text, type, modifier, degrees, components, drivingSide = "driving_side" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        maneuverType = try c.decodeIfPresent(String.self, forKey: .type).flatMap(ManeuverType.init(rawValue:))
        maneuverDirection = try c.decodeIfPresent(String.self, forKey: .modifier).flatMap(ManeuverDirection.init(rawValue:))
        finalHeading = try c.decodeIfPresent(Double.self, forKey: .degrees)
        drivingSide = try c.decodeIfPresent(String.self, forKey: .drivingSide).flatMap(DrivingSide.init(rawValue:))
        components = try c.decodeIfPresent([Component].self, forKey: .components) ?? []
    }
}

/// Words to speak from `distanceAlongStep` metres before the end of its step.
public final class SpokenInstruction: Decodable, Equatable {
    public let distanceAlongStep: LocationDistance
    public let text: String
    public let ssmlText: String?

    enum CodingKeys: String, CodingKey { case distanceAlongGeometry, announcement, ssmlAnnouncement }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distanceAlongStep = try c.decodeIfPresent(Double.self, forKey: .distanceAlongGeometry) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .announcement) ?? ""
        ssmlText = try c.decodeIfPresent(String.self, forKey: .ssmlAnnouncement)
    }

    public static func == (l: SpokenInstruction, r: SpokenInstruction) -> Bool { l === r }
}
