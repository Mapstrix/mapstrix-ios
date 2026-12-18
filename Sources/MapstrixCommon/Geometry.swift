import CoreLocation
import Foundation

public typealias LocationCoordinate2D = CLLocationCoordinate2D
public typealias LocationDistance = CLLocationDistance
public typealias LocationDirection = CLLocationDirection

/// A GeoJSON-style line, like Turf's `LineString`.
public struct LineString: Equatable {
    public var coordinates: [LocationCoordinate2D]

    public init(_ coordinates: [LocationCoordinate2D]) { self.coordinates = coordinates }

    /// Decode an encoded polyline (precision 5 for `polyline`, 6 for `polyline6`).
    public init(encodedPolyline: String, precision: Int) throws {
        coordinates = try Polyline.decode(encodedPolyline, precision: precision)
    }

    /// Length in metres.
    public func distance(from start: LocationCoordinate2D? = nil, to end: LocationCoordinate2D? = nil) -> LocationDistance {
        guard coordinates.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<coordinates.count { total += coordinates[i - 1].distance(to: coordinates[i]) }
        return total
    }

    /// The point `distance` metres along the line; clamps to the ends.
    public func coordinateFromStart(distance: LocationDistance) -> LocationCoordinate2D? {
        guard let first = coordinates.first else { return nil }
        if distance <= 0 { return first }
        var travelled = 0.0
        for i in 0..<(coordinates.count - 1) {
            let seg = coordinates[i].distance(to: coordinates[i + 1])
            if travelled + seg >= distance, seg > 0 {
                return coordinates[i].coordinate(at: distance - travelled, facing: coordinates[i].direction(to: coordinates[i + 1]))
            }
            travelled += seg
        }
        return coordinates.last
    }

    /// Closest point on the line to `coordinate`, like Turf's `closestCoordinate(to:)`.
    public func closestCoordinate(to coordinate: LocationCoordinate2D) -> IndexedCoordinate? {
        guard let first = coordinates.first else { return nil }
        if coordinates.count == 1 { return IndexedCoordinate(coordinate: first, index: 0, distance: 0, distanceFromLine: coordinate.distance(to: first)) }
        var best: IndexedCoordinate?
        var travelled = 0.0
        for i in 0..<(coordinates.count - 1) {
            let a = coordinates[i], b = coordinates[i + 1]
            let snapped = Geometry.project(coordinate, ontoSegmentFrom: a, to: b)
            let d = coordinate.distance(to: snapped)
            if best == nil || d < best!.distanceFromLine {
                best = IndexedCoordinate(coordinate: snapped, index: i, distance: travelled + a.distance(to: snapped), distanceFromLine: d)
            }
            travelled += a.distance(to: b)
        }
        return best
    }

    public static func == (l: LineString, r: LineString) -> Bool {
        l.coordinates.count == r.coordinates.count && zip(l.coordinates, r.coordinates).allSatisfy { $0.latitude == $1.latitude && $0.longitude == $1.longitude }
    }
}

/// A point on a line: `index` of the segment's first vertex, `distance` along the line from its start,
/// `distanceFromLine` from the query point.
public struct IndexedCoordinate {
    public let coordinate: LocationCoordinate2D
    public let index: Int
    public let distance: LocationDistance
    public let distanceFromLine: LocationDistance
}

public enum Geometry {
    /// Mean Earth radius used by Turf.
    public static let earthRadius: Double = 6_371_008.8

    /// Local equirectangular projection; accurate well under a metre at street scale.
    public static func project(_ p: LocationCoordinate2D, ontoSegmentFrom a: LocationCoordinate2D, to b: LocationCoordinate2D) -> LocationCoordinate2D {
        let kx = cos(a.latitude * .pi / 180)
        let ax = a.longitude * kx, bx = b.longitude * kx, px = p.longitude * kx
        let dx = bx - ax, dy = b.latitude - a.latitude
        let len2 = dx * dx + dy * dy
        if len2 == 0 { return a }
        let t = min(max(((px - ax) * dx + (p.latitude - a.latitude) * dy) / len2, 0), 1)
        return LocationCoordinate2D(latitude: a.latitude + t * dy, longitude: a.longitude + t * (b.longitude - a.longitude))
    }
}

extension CLLocationCoordinate2D {
    /// Great-circle distance in metres (haversine).
    public func distance(to other: CLLocationCoordinate2D) -> CLLocationDistance {
        let dLat = (other.latitude - latitude) * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let s1 = sin(dLat / 2), s2 = sin(dLon / 2)
        let a = s1 * s1 + cos(latitude * .pi / 180) * cos(other.latitude * .pi / 180) * s2 * s2
        return 2 * atan2(sqrt(a), sqrt(1 - a)) * Geometry.earthRadius
    }

    /// Initial bearing to `other`, 0–360 (0 = north).
    public func direction(to other: CLLocationCoordinate2D) -> CLLocationDirection {
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The coordinate `distance` metres away along `direction`.
    public func coordinate(at distance: CLLocationDistance, facing direction: CLLocationDirection) -> CLLocationCoordinate2D {
        let lat1 = latitude * .pi / 180, lon1 = longitude * .pi / 180
        let brg = direction * .pi / 180
        let d = distance / Geometry.earthRadius
        let lat2 = asin(sin(lat1) * cos(d) + cos(lat1) * sin(d) * cos(brg))
        let lon2 = lon1 + atan2(sin(brg) * sin(d) * cos(lat1), cos(d) - sin(lat1) * sin(lat2))
        return CLLocationCoordinate2D(latitude: lat2 * 180 / .pi, longitude: lon2 * 180 / .pi)
    }
}

/// Google encoded polyline algorithm, as used by Directions `geometry` fields.
public enum Polyline {
    public struct DecodingError: Error {}

    public static func decode(_ encoded: String, precision: Int) throws -> [LocationCoordinate2D] {
        let factor = pow(10.0, Double(precision))
        let bytes = Array(encoded.utf8)
        var out: [LocationCoordinate2D] = []
        out.reserveCapacity(bytes.count / 4)
        var index = 0
        var lat: Int64 = 0, lng: Int64 = 0
        while index < bytes.count {
            for axis in 0..<2 {
                var result: Int64 = 0, shift: Int64 = 0, b: Int64
                repeat {
                    guard index < bytes.count else { throw DecodingError() }
                    b = Int64(bytes[index]) - 63
                    index += 1
                    result |= (b & 0x1f) << shift
                    shift += 5
                } while b >= 0x20
                let delta = (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
                if axis == 0 { lat += delta } else { lng += delta }
            }
            out.append(LocationCoordinate2D(latitude: Double(lat) / factor, longitude: Double(lng) / factor))
        }
        return out
    }

    public static func encode(_ coordinates: [LocationCoordinate2D], precision: Int) -> String {
        let factor = pow(10.0, Double(precision))
        var out = ""
        var lastLat: Int64 = 0, lastLng: Int64 = 0
        func value(_ v: Int64) {
            var v = v < 0 ? ~(v << 1) : (v << 1)
            while v >= 0x20 {
                out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63)))
                v >>= 5
            }
            out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
        }
        for c in coordinates {
            let la = Int64((c.latitude * factor).rounded()), ln = Int64((c.longitude * factor).rounded())
            value(la - lastLat); value(ln - lastLng)
            lastLat = la; lastLng = ln
        }
        return out
    }
}
