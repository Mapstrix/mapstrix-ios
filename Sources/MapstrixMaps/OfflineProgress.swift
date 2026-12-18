import Foundation

/// Download progress, like MapboxCommon's `TileRegionLoadProgress`.
public struct TileRegionLoadProgress: Equatable {
    public let completedResourceCount: UInt64
    /// Grows at the start, until `isRequiredResourceCountPrecise`.
    public let requiredResourceCount: UInt64
    /// Bytes stored for this region.
    public let completedResourceSize: UInt64
    public let isRequiredResourceCountPrecise: Bool
}

/// Progress of one style of a region.
struct PartStatus {
    var completed: UInt64 = 0
    var required: UInt64 = 0
    var size: UInt64 = 0
    var tileSize: UInt64 = 0
    var precise = false
    var complete = false

    /// Adds up a region's styles. Styles that have not started (nil) are expected to need as much as the largest known
    /// one, so progress never runs backwards. Their tiles are the same files, so those bytes count once.
    static func combine(_ parts: [PartStatus?]) -> TileRegionLoadProgress {
        let known = parts.compactMap { $0 }
        let largest = known.map(\.required).max() ?? 0
        let required = known.map { max($0.required, $0.complete ? 0 : largest) }.reduce(0, +) + UInt64(parts.count - known.count) * largest
        let shared = known.map(\.tileSize).max() ?? 0
        return TileRegionLoadProgress(
            completedResourceCount: known.map(\.completed).reduce(0, +),
            requiredResourceCount: required,
            completedResourceSize: known.map { $0.size - min($0.size, $0.tileSize) }.reduce(0, +) + shared,
            isRequiredResourceCountPrecise: known.contains(where: \.precise)
        )
    }
}
