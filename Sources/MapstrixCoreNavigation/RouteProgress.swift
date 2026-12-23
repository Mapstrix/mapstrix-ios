import Foundation

// Progress along the active route. Names follow MapboxCoreNavigation for iOS (`RouteProgress`,
// `RouteLegProgress`, `RouteStepProgress`). Distances in metres, durations in seconds. Snapshots: a new
// one is produced for every location update.

public enum RouteProgressState {
    /// A route is set but no location has been matched yet.
    case initialized
    case tracking
    case complete
    case offRoute
    /// Location is not on the route yet (for example, before the first good fix).
    case uncertain
}

/// The next road closure on the route.
public struct UpcomingRoadClosure: Equatable {
    public let incident: Incident
    /// Metres to where the closed stretch starts; 0 on the stretch itself.
    public let distance: LocationDistance
}

public final class RouteProgress {
    public let route: Route
    public let routeOptions: RouteOptions?
    public let legIndex: Int
    public let state: RouteProgressState
    public let currentLegProgress: RouteLegProgress
    public let distanceRemaining: LocationDistance
    public let distanceTraveled: LocationDistance
    public let durationRemaining: TimeInterval
    public let fractionTraveled: Double
    /// Index into the whole route's step geometry of the segment the user is on.
    public let shapeIndex: Int
    /// A road closure close ahead, from about a minute's drive away until it is passed.
    public let upcomingRoadClosure: UpcomingRoadClosure?

    init(route: Route, routeOptions: RouteOptions?, legIndex: Int, state: RouteProgressState, currentLegProgress: RouteLegProgress,
         distanceRemaining: LocationDistance, distanceTraveled: LocationDistance, durationRemaining: TimeInterval,
         fractionTraveled: Double, shapeIndex: Int, upcomingRoadClosure: UpcomingRoadClosure? = nil) {
        self.route = route
        self.routeOptions = routeOptions
        self.legIndex = legIndex
        self.state = state
        self.currentLegProgress = currentLegProgress
        self.distanceRemaining = distanceRemaining
        self.distanceTraveled = distanceTraveled
        self.durationRemaining = durationRemaining
        self.fractionTraveled = fractionTraveled
        self.shapeIndex = shapeIndex
        self.upcomingRoadClosure = upcomingRoadClosure
    }

    public var currentLeg: RouteLeg { route.legs[legIndex] }
    public var isFinalLeg: Bool { legIndex == route.legs.count - 1 }
    public var routeIsComplete: Bool { state == .complete }
    public var remainingLegs: [RouteLeg] { Array(route.legs.suffix(from: legIndex + 1)) }
    public var upcomingLeg: RouteLeg? { route.legs.indices.contains(legIndex + 1) ? route.legs[legIndex + 1] : nil }
    /// Stops still ahead, counting the final destination.
    public var remainingWaypoints: [Waypoint] { route.legs.suffix(from: legIndex).compactMap { $0.destination } }
}

public final class RouteLegProgress {
    public let leg: RouteLeg
    public let stepIndex: Int
    public let distanceTraveled: LocationDistance
    public let distanceRemaining: LocationDistance
    public let durationRemaining: TimeInterval
    public let fractionTraveled: Double
    public let currentStepProgress: RouteStepProgress
    /// The speed limit here, in the units on the signs. Nil where it is not known and while off the route; infinite where there is none.
    /// From map data, which can be out of date: signs always come first.
    public let currentSpeedLimit: Measurement<UnitSpeed>?
    public internal(set) var userHasArrivedAtWaypoint: Bool

    init(leg: RouteLeg, stepIndex: Int, distanceTraveled: LocationDistance, distanceRemaining: LocationDistance,
         durationRemaining: TimeInterval, fractionTraveled: Double, currentStepProgress: RouteStepProgress, currentSpeedLimit: Measurement<UnitSpeed>? = nil, arrived: Bool) {
        self.leg = leg
        self.stepIndex = stepIndex
        self.distanceTraveled = distanceTraveled
        self.distanceRemaining = distanceRemaining
        self.durationRemaining = durationRemaining
        self.fractionTraveled = fractionTraveled
        self.currentStepProgress = currentStepProgress
        self.currentSpeedLimit = currentSpeedLimit
        userHasArrivedAtWaypoint = arrived
    }

    public var currentStep: RouteStep { leg.steps[stepIndex] }
    public var upcomingStep: RouteStep? { leg.steps.indices.contains(stepIndex + 1) ? leg.steps[stepIndex + 1] : nil }
    public var followOnStep: RouteStep? { leg.steps.indices.contains(stepIndex + 2) ? leg.steps[stepIndex + 2] : nil }
    public var remainingSteps: [RouteStep] { Array(leg.steps.suffix(from: stepIndex + 1)) }
}

public final class RouteStepProgress {
    public let step: RouteStep
    public let distanceTraveled: LocationDistance
    public let distanceRemaining: LocationDistance
    public let fractionTraveled: Double
    public let durationRemaining: TimeInterval
    /// The step's own line.
    public let stepShape: LineString
    /// The banner that should be on screen now.
    public let currentVisualInstruction: VisualInstructionBanner?
    /// The most recent voice instruction that was due.
    public let currentSpokenInstruction: SpokenInstruction?

    init(step: RouteStep, distanceTraveled: LocationDistance, distanceRemaining: LocationDistance, fractionTraveled: Double,
         durationRemaining: TimeInterval, stepShape: LineString, visual: VisualInstructionBanner?, spoken: SpokenInstruction?) {
        self.step = step
        self.distanceTraveled = distanceTraveled
        self.distanceRemaining = distanceRemaining
        self.fractionTraveled = fractionTraveled
        self.durationRemaining = durationRemaining
        self.stepShape = stepShape
        currentVisualInstruction = visual
        currentSpokenInstruction = spoken
    }

    /// Metres to the end of this step, where the next maneuver happens.
    public var userDistanceToManeuverLocation: LocationDistance { distanceRemaining }
    public var visualInstructionIndex: Int? { currentVisualInstruction.flatMap { v in step.instructionsDisplayedAlongStep?.firstIndex { $0 === v } } }
    public var spokenInstructionIndex: Int? { currentSpokenInstruction.flatMap { v in step.instructionsSpokenAlongStep?.firstIndex { $0 === v } } }
}
