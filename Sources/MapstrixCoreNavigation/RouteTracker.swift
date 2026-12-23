import Foundation

/// Tuning for `RouteTracker`. Distances in metres.
public struct RouteTrackerOptions {
    /// Never call the user off-route closer than this to the route.
    public var offRouteMinimumDistance: LocationDistance = 30
    /// Always call the user off-route further than this (after `offRouteConsecutiveUpdates` fixes).
    public var offRouteMaximumDistance: LocationDistance = 100
    /// The off-route threshold grows with GPS inaccuracy: `accuracy × factor`, clamped to the limits above.
    public var offRouteAccuracyFactor: Double = 1.5
    /// Fixes in a row beyond the threshold before declaring off-route; filters single GPS jumps.
    public var offRouteConsecutiveUpdates = 2
    /// Arrive at a waypoint when this close to the end of its leg.
    public var arrivalDistance: LocationDistance = 30
    /// Move on to the next leg automatically after a waypoint arrival.
    public var autoAdvanceLegs = true
    /// Snap the reported location onto the route while on it.
    public var snapToRoute = true
    /// How far ahead of the last match to search, at least. Faster speeds search further.
    public var lookaheadDistance: LocationDistance = 500
    /// Warn of a road closure this far ahead, at least. Faster speeds warn a minute ahead, up to 3 km.
    public var roadClosureAlertDistance: LocationDistance = 800

    public init() {}
}

/// Everything one location update produced. "New" fields are nil or false when nothing changed.
public struct RouteTrackerUpdate {
    public let routeProgress: RouteProgress
    /// Snapped to the route when on it, otherwise the raw fix.
    public let location: CLLocation
    /// Metres between the raw fix and the route.
    public let distanceFromRoute: LocationDistance
    public let isOffRoute: Bool
    public let offRouteChanged: Bool
    public let newVisualInstruction: VisualInstructionBanner?
    public let newSpokenInstruction: SpokenInstruction?
    /// A road closure to warn of now. Each comes once.
    public let newRoadClosure: UpcomingRoadClosure?
    /// Index of the leg just finished at an intermediate waypoint.
    public let arrivedAtWaypointLegIndex: Int?
    public let arrivedAtFinalDestination: Bool
}

/// The navigation engine: matches location fixes to a route and works out progress, the instruction to show,
/// what to say, off-route and arrival. Single-threaded; `NavigationService` feeds it fixes. Same algorithm as
/// the Android SDK's `RouteTracker`; written from scratch for Mapstrix.
public final class RouteTracker {
    public let route: Route
    public let routeOptions: RouteOptions?
    public let options: RouteTrackerOptions
    public private(set) var legIndex: Int

    private let legs: [LegGeometry]
    private let legPointOffsets: [Int]
    private var along = 0.0
    private var segment = 0
    private var offRouteCount = 0
    private var offRoute = false
    private var complete = false
    private var matched = false
    private var bannerKey: [Int]?
    private var currentBanner: VisualInstructionBanner?
    private var lastVoice: SpokenInstruction?
    private var announced = Set<[Int]>()
    private var arrivedAtLeg = false
    private var warnedClosures = Set<[Int]>()

    public init(route: Route, routeOptions: RouteOptions? = nil, options: RouteTrackerOptions = RouteTrackerOptions(), legIndex: Int = 0) {
        precondition(!route.legs.isEmpty, "route has no legs")
        precondition(route.legs.allSatisfy { !$0.steps.isEmpty }, "route has no steps; request it with includesSteps")
        precondition(route.legs.indices.contains(legIndex), "leg index out of range")
        self.route = route
        self.routeOptions = routeOptions
        self.options = options
        self.legIndex = legIndex
        legs = route.legs.map { LegGeometry($0.steps) }
        var offsets = [0]
        for l in legs.dropLast() { offsets.append(offsets.last! + l.points.count) }
        legPointOffsets = offsets
    }

    /// Progress before any fix: start of the current leg, state `.initialized`.
    public func initialProgress() -> RouteProgress { progress(.initialized) }

    /// Jump to the start of leg `index`, for example to skip a stop.
    public func navigateToLeg(_ index: Int) {
        precondition(route.legs.indices.contains(index), "leg index out of range")
        resetLeg(index)
    }

    public func update(_ location: CLLocation) -> RouteTrackerUpdate {
        if complete {
            return RouteTrackerUpdate(routeProgress: progress(.complete), location: location, distanceFromRoute: 0, isOffRoute: false,
                                      offRouteChanged: false, newVisualInstruction: nil, newSpokenInstruction: nil, newRoadClosure: nil,
                                      arrivedAtWaypointLegIndex: nil, arrivedAtFinalDestination: false)
        }
        var arrivedLeg: Int?
        var arrivedFinal = false

        var m = match(location)
        let threshold = offRouteThreshold(location)
        let wasOffRoute = offRoute
        offRouteCount = m.deviation > threshold ? offRouteCount + 1 : 0
        offRoute = offRouteCount >= options.offRouteConsecutiveUpdates
        if !offRoute && m.deviation <= threshold {
            along = m.global ? m.along : max(m.along, along)
            segment = m.segment
            matched = true
        }

        if !offRoute && matched && legs[legIndex].length - along <= options.arrivalDistance {
            if legIndex < legs.count - 1 {
                arrivedLeg = legIndex
                if options.autoAdvanceLegs {
                    resetLeg(legIndex + 1)
                    m = match(location)
                    if m.deviation <= threshold { along = m.along; segment = m.segment }
                }
            } else {
                arrivedFinal = true
                complete = true
            }
        }

        let state: RouteProgressState = complete ? .complete : offRoute ? .offRoute : !matched ? .uncertain : .tracking
        let (stepIndex, stepFraction) = stepAt(legIndex, along)
        let step = route.legs[legIndex].steps[stepIndex]
        let stepRemaining = step.distance * (1 - stepFraction)
        let newBanner = state == .offRoute ? nil : updateBanner(stepIndex, step, stepRemaining)
        let newVoice = state == .offRoute ? nil : updateVoice(stepIndex, step, stepRemaining)

        let onRoute = state == .tracking
        let closure = onRoute ? closureAhead(speed: max(location.speed, 0)) : nil
        let newClosure = closure.flatMap { warnedClosures.insert($0.key).inserted ? $0.closure : nil }

        var enhanced = location
        if options.snapToRoute && !offRoute && m.deviation <= threshold {
            let leg = legs[legIndex]
            let seg = max(0, min(segment, leg.points.count - 2))
            let course = leg.points.count > 1 ? leg.points[seg].direction(to: leg.points[seg + 1]) : location.course
            enhanced = CLLocation(coordinate: m.point, altitude: location.altitude, horizontalAccuracy: location.horizontalAccuracy,
                                  verticalAccuracy: location.verticalAccuracy, course: course, speed: location.speed, timestamp: location.timestamp)
        }

        return RouteTrackerUpdate(routeProgress: progress(state, closure: closure?.closure), location: enhanced, distanceFromRoute: m.deviation,
                                  isOffRoute: offRoute, offRouteChanged: offRoute != wasOffRoute,
                                  newVisualInstruction: newBanner, newSpokenInstruction: newVoice, newRoadClosure: newClosure,
                                  arrivedAtWaypointLegIndex: arrivedLeg, arrivedAtFinalDestination: arrivedFinal)
    }

    private func resetLeg(_ index: Int) {
        legIndex = index
        along = 0
        segment = 0
        offRouteCount = 0
        offRoute = false
    }

    private func offRouteThreshold(_ location: CLLocation) -> LocationDistance {
        let byAccuracy = max(location.horizontalAccuracy, 0) * options.offRouteAccuracyFactor
        return min(max(byAccuracy, options.offRouteMinimumDistance), options.offRouteMaximumDistance)
    }

    private struct Match { let point: LocationCoordinate2D; let segment: Int; let along: Double; let deviation: Double; let global: Bool }

    /// Nearest point ahead of the last match; falls back to the whole leg so the user can rejoin anywhere.
    private func match(_ location: CLLocation) -> Match {
        let leg = legs[legIndex]
        let p = location.coordinate
        if leg.points.count < 2 { return Match(point: leg.points[0], segment: 0, along: 0, deviation: p.distance(to: leg.points[0]), global: false) }
        let lookahead = max(options.lookaheadDistance, max(location.speed, 0) * 30)
        let from = max(segment - 2, 0)
        var to = segment
        while to < leg.points.count - 2 && leg.cumulative[to + 1] - leg.cumulative[segment] < lookahead { to += 1 }
        let l = leg.nearest(p, from, to)
        let local = Match(point: l.point, segment: l.segment, along: l.along, deviation: l.deviation, global: false)
        if local.deviation <= offRouteThreshold(location) { return local }
        let g = leg.nearest(p, 0, leg.points.count - 2)
        return g.deviation < local.deviation ? Match(point: g.point, segment: g.segment, along: g.along, deviation: g.deviation, global: true) : local
    }

    private func stepAt(_ leg: Int, _ distance: Double) -> (Int, Double) {
        let g = legs[leg]
        var i = 0
        while i < g.stepStart.count - 1 && g.stepStart[i + 1] <= distance { i += 1 }
        let length = g.stepLength[i]
        let fraction = length <= 0 ? 1.0 : min(max((distance - g.stepStart[i]) / length, 0), 1)
        return (i, fraction)
    }

    private func updateBanner(_ stepIndex: Int, _ step: RouteStep, _ stepRemaining: Double) -> VisualInstructionBanner? {
        guard let banners = step.instructionsDisplayedAlongStep, !banners.isEmpty else { return nil }
        // Show the closest banner whose trigger distance we have passed; before any, the first one.
        var chosen = banners.indices.max { banners[$0].distanceAlongStep < banners[$1].distanceAlongStep }!
        for i in banners.indices {
            let d = banners[i].distanceAlongStep
            if d >= stepRemaining && d < banners[chosen].distanceAlongStep { chosen = i }
        }
        let key = [legIndex, stepIndex, chosen]
        if key == bannerKey { return nil }
        bannerKey = key
        currentBanner = banners[chosen]
        return currentBanner
    }

    private func updateVoice(_ stepIndex: Int, _ step: RouteStep, _ stepRemaining: Double) -> SpokenInstruction? {
        let voices = step.instructionsSpokenAlongStep ?? []
        var due: Int?
        for i in voices.indices {
            let key = [legIndex, stepIndex, i]
            let d = voices[i].distanceAlongStep
            if d >= stepRemaining && !announced.contains(key) {
                announced.insert(key)
                // If several became due at once (a GPS jump), say only the most specific one.
                if due == nil || d < voices[due!].distanceAlongStep { due = i }
            }
        }
        guard let due else { return nil }
        lastVoice = voices[due]
        return lastVoice
    }

    /// Closed stretches from here to the end of the route, nearest first, as [leg, index in the leg] and metres to the start.
    private func closuresAhead() -> [(key: [Int], closure: UpcomingRoadClosure)] {
        var found: [(key: [Int], closure: UpcomingRoadClosure)] = []
        var legStart = -along
        for l in legIndex..<legs.count {
            let cumulative = legs[l].cumulative
            for (i, incident) in (route.legs[l].incidents ?? []).enumerated() where incident.roadIsClosed == true {
                let end = legStart + cumulative[min(incident.shapeIndexRange.upperBound, cumulative.count - 1)]
                guard end > 0 else { continue }
                let start = legStart + cumulative[min(incident.shapeIndexRange.lowerBound, cumulative.count - 1)]
                found.append(([l, i], UpcomingRoadClosure(incident: incident, distance: max(start, 0))))
            }
            legStart += legs[l].length
        }
        return found.sorted { $0.closure.distance < $1.closure.distance }
    }

    /// Known closures the driver has not passed yet.
    var closuresLeft: Int { closuresAhead().count }

    private func closureAhead(speed: Double) -> (key: [Int], closure: UpcomingRoadClosure)? {
        let reach = max(options.roadClosureAlertDistance, min(speed * 60, 3000))
        // Once warned of, it stays until passed, also when the driver slows down.
        return closuresAhead().first { $0.closure.distance <= reach || warnedClosures.contains($0.key) }
    }

    /// By distance, not by the matched segment, which can step back and make the limit flicker where it changes.
    private func speedLimit() -> Measurement<UnitSpeed>? {
        guard let limits = route.legs[legIndex].segmentMaximumSpeedLimits else { return nil }
        let cumulative = legs[legIndex].cumulative
        var i = segment
        while i < cumulative.count - 2 && cumulative[i + 1] <= along { i += 1 }
        return limits.indices.contains(i) ? limits[i] : nil
    }

    private func progress(_ state: RouteProgressState, closure: UpcomingRoadClosure? = nil) -> RouteProgress {
        let leg = route.legs[legIndex]
        let geometry = legs[legIndex]
        let distanceOnLeg = state == .complete ? geometry.length : along
        let (stepIndex, stepFraction) = stepAt(legIndex, distanceOnLeg)
        let step = leg.steps[stepIndex]

        let stepRemaining = step.distance * (1 - stepFraction)
        let stepDurationRemaining = step.expectedTravelTime * (1 - stepFraction)
        let laterSteps = leg.steps.suffix(from: stepIndex + 1)
        let legRemaining = stepRemaining + laterSteps.reduce(0) { $0 + $1.distance }
        let legDurationRemaining = stepDurationRemaining + laterSteps.reduce(0) { $0 + $1.expectedTravelTime }
        let laterLegs = route.legs.suffix(from: legIndex + 1)
        let routeRemaining = legRemaining + laterLegs.reduce(0) { $0 + $1.distance }
        let routeDurationRemaining = legDurationRemaining + laterLegs.reduce(0) { $0 + $1.expectedTravelTime }

        let stepProgress = RouteStepProgress(step: step, distanceTraveled: step.distance - stepRemaining, distanceRemaining: stepRemaining,
                                             fractionTraveled: stepFraction, durationRemaining: stepDurationRemaining,
                                             stepShape: LineString(geometry.stepPoints(stepIndex)), visual: currentBanner, spoken: lastVoice)
        let legTraveled = max(leg.distance - legRemaining, 0)
        let legProgress = RouteLegProgress(leg: leg, stepIndex: stepIndex, distanceTraveled: legTraveled, distanceRemaining: legRemaining,
                                           durationRemaining: legDurationRemaining,
                                           fractionTraveled: leg.distance > 0 ? min(max(legTraveled / leg.distance, 0), 1) : 1,
                                           currentStepProgress: stepProgress, currentSpeedLimit: state == .tracking ? speedLimit() : nil,
                                           arrived: state == .complete)
        let routeTraveled = max(route.distance - routeRemaining, 0)
        return RouteProgress(route: route, routeOptions: routeOptions, legIndex: legIndex, state: state, currentLegProgress: legProgress,
                             distanceRemaining: routeRemaining, distanceTraveled: routeTraveled, durationRemaining: routeDurationRemaining,
                             fractionTraveled: route.distance > 0 ? min(max(routeTraveled / route.distance, 0), 1) : 1,
                             shapeIndex: legPointOffsets[legIndex] + segment, upcomingRoadClosure: closure)
    }
}

/// A leg's step geometries joined into one line, with cumulative distances for fast lookups.
struct LegGeometry {
    let points: [LocationCoordinate2D]
    let cumulative: [Double]
    let stepStart: [Double]
    let stepLength: [Double]
    let stepFirstPoint: [Int]

    var length: Double { cumulative.last ?? 0 }

    init(_ steps: [RouteStep]) {
        var points: [LocationCoordinate2D] = []
        var stepFirst = [Int](repeating: 0, count: steps.count)
        for (s, step) in steps.enumerated() {
            let geom = step.shape?.coordinates.isEmpty == false ? step.shape!.coordinates : [step.maneuverLocation]
            let joins = !points.isEmpty && points.last!.distance(to: geom[0]) < 0.5
            stepFirst[s] = joins ? points.count - 1 : points.count
            points += joins ? Array(geom.dropFirst()) : geom
        }
        if points.count == 1 { points.append(points[0]) }
        var cumulative = [Double](repeating: 0, count: points.count)
        for i in 1..<points.count { cumulative[i] = cumulative[i - 1] + points[i - 1].distance(to: points[i]) }
        let starts = stepFirst.map { cumulative[min($0, points.count - 1)] }
        self.points = points
        self.cumulative = cumulative
        stepStart = starts
        stepLength = starts.indices.map { ($0 + 1 < starts.count ? starts[$0 + 1] : cumulative.last!) - starts[$0] }
        stepFirstPoint = stepFirst
    }

    func stepPoints(_ step: Int) -> [LocationCoordinate2D] {
        let start = stepFirstPoint[step]
        let end = step + 1 < stepFirstPoint.count ? stepFirstPoint[step + 1] : points.count - 1
        return Array(points[start...min(end, points.count - 1)])
    }

    struct Nearest { let point: LocationCoordinate2D; let segment: Int; let along: Double; let deviation: Double }

    /// Nearest point on segments `from`...`to` (inclusive, by first vertex).
    func nearest(_ p: LocationCoordinate2D, _ from: Int, _ to: Int) -> Nearest {
        var best: Nearest?
        for i in from...to {
            let snapped = Geometry.project(p, ontoSegmentFrom: points[i], to: points[i + 1])
            let d = p.distance(to: snapped)
            if best == nil || d < best!.deviation {
                best = Nearest(point: snapped, segment: i, along: cumulative[i] + points[i].distance(to: snapped), deviation: d)
            }
        }
        return best!
    }
}
