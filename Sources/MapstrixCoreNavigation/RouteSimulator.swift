import Foundation

/// Drives along a route and produces location fixes, for the simulator, demos and tests. Each step is driven
/// at its own average speed from the route's durations, times `speedMultiplier`.
public struct RouteSimulator {
    private struct Segment { let from: LocationCoordinate2D; let to: LocationCoordinate2D; let length: Double; let speed: Double }
    private static let defaultSpeed = 10.0, minSpeed = 2.0, maxSpeed = 40.0

    private let segments: [Segment]
    public let interval: TimeInterval
    public let startDate: Date

    public init(route: Route, speedMultiplier: Double = 1, interval: TimeInterval = 1, startDate: Date = Date(timeIntervalSince1970: 0)) {
        var segs: [Segment] = []
        for leg in route.legs {
            for step in leg.steps {
                guard let pts = step.shape?.coordinates, pts.count > 1 else { continue }
                let speed = step.expectedTravelTime > 0 ? step.distance / step.expectedTravelTime : Self.defaultSpeed
                for i in 0..<(pts.count - 1) {
                    let len = pts[i].distance(to: pts[i + 1])
                    if len > 0 { segs.append(Segment(from: pts[i], to: pts[i + 1], length: len, speed: min(max(speed, Self.minSpeed), Self.maxSpeed) * speedMultiplier)) }
                }
            }
        }
        segments = segs
        self.interval = interval
        self.startDate = startDate
    }

    /// Every fix from start to destination, one per interval, plus the exact end point.
    public func locations() -> [CLLocation] {
        guard let last = segments.last else { return [] }
        var out: [CLLocation] = []
        var time = startDate
        var segIndex = 0
        var offset = 0.0
        while segIndex < segments.count {
            let seg = segments[segIndex]
            let course = seg.from.direction(to: seg.to)
            let p = seg.from.coordinate(at: offset, facing: course)
            out.append(CLLocation(coordinate: p, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: -1, course: course, speed: seg.speed, timestamp: time))
            time += interval
            var travel = seg.speed * interval
            while segIndex < segments.count && offset + travel >= segments[segIndex].length {
                travel -= segments[segIndex].length - offset
                offset = 0
                segIndex += 1
                if segIndex < segments.count { travel = travel / segments[segIndex - 1].speed * segments[segIndex].speed }
            }
            offset += travel
        }
        out.append(CLLocation(coordinate: last.to, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: -1, course: last.from.direction(to: last.to), speed: 0, timestamp: time))
        return out
    }
}
