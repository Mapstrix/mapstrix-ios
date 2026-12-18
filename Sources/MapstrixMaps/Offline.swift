#if canImport(UIKit) && canImport(MapLibre)
import CoreLocation
import MapLibre
import MapstrixCommon
import UIKit

/// Stops a running operation, like MapboxCommon's `Cancelable`.
public protocol Cancelable: AnyObject {
    func cancel()
}

/// Which style and zoom levels to download, like MapboxMaps' `TilesetDescriptorOptions`.
/// Zoom 15 has the most detailed tiles there are: closer zooms are drawn from those.
public struct TilesetDescriptorOptions {
    public var styleURI: StyleURI
    public var zoomRange: ClosedRange<UInt8>
    public init(styleURI: StyleURI, zoomRange: ClosedRange<UInt8> = 0...15) {
        self.styleURI = styleURI
        self.zoomRange = min(zoomRange.lowerBound, 15)...min(zoomRange.upperBound, 15)
    }
}

/// Made by `OfflineManager.createTilesetDescriptor(for:)`.
public struct TilesetDescriptor {
    let options: TilesetDescriptorOptions
}

/// What to download, like MapboxCommon's `TileRegionLoadOptions`. The area is a bounding box.
public struct TileRegionLoadOptions {
    public var southwest: CLLocationCoordinate2D
    public var northeast: CLLocationCoordinate2D
    /// One per style. Styles share tiles, so light and dark together take barely more space than one.
    public var descriptors: [TilesetDescriptor]
    /// Your own text, returned in `TileRegion.metadata`.
    public var metadata: String?
    public init(southwest: CLLocationCoordinate2D, northeast: CLLocationCoordinate2D, descriptors: [TilesetDescriptor], metadata: String? = nil) {
        self.southwest = southwest
        self.northeast = northeast
        self.descriptors = descriptors
        self.metadata = metadata
    }
}

/// A downloaded (or partly downloaded) region, like MapboxCommon's `TileRegion`.
public struct TileRegion {
    public let id: String
    public let completedResourceCount: UInt64
    public let requiredResourceCount: UInt64
    public let completedResourceSize: UInt64
    public let isComplete: Bool
    public let metadata: String?
}

public enum TileRegionError: LocalizedError {
    case canceled
    case other(String)
    public var errorDescription: String? {
        switch self {
        case .canceled: return "Canceled"
        case .other(let message): return message
        }
    }
}

/// Map areas stored on the device, like MapboxCommon's `TileStore`. A region holds everything the map needs there:
/// tiles, styles, fonts and icons. Maps use it by themselves when there is no connection. Callbacks run on the main thread.
///
/// Downloads belong to the access token and base URL they were made with. After changing either, call
/// `loadTileRegion` again with the same id: it replaces the old download.
public final class TileStore {
    public static let `default` = TileStore()

    private var jobs: [String: Job] = [:]
    private var storage: MLNOfflineStorage { .shared }

    private init() {}

    /// Downloads a region, or continues one that was interrupted. Calling it with the same id and another area or style
    /// replaces that region. Cancelling keeps what is already downloaded, so a later call carries on from there.
    ///
    /// `onError` reports problems that don't end the download, such as a lost connection: it resumes by itself.
    @discardableResult
    public func loadTileRegion(forId id: String,
                               loadOptions: TileRegionLoadOptions,
                               progress: @escaping (TileRegionLoadProgress) -> Void = { _ in },
                               onError: @escaping (Error) -> Void = { _ in },
                               completion: @escaping (Result<TileRegion, Error>) -> Void = { _ in }) -> Cancelable {
        let job = Job(store: self, id: id, options: loadOptions, progress: progress, onError: onError, completion: completion)
        onMain {
            self.jobs[id]?.cancel()
            self.jobs[id] = job
            job.start()
        }
        return job
    }

    public func allTileRegions(completion: @escaping (Result<[TileRegion], Error>) -> Void) {
        withPacks { packs in
            self.refresh(packs) {
                let groups = Dictionary(grouping: packs, by: { Tag(pack: $0)!.id })
                completion(.success(groups.map { Self.tileRegion(id: $0.key, packs: $0.value) }.sorted { $0.id < $1.id }))
            }
        }
    }

    public func tileRegion(forId id: String, completion: @escaping (Result<TileRegion?, Error>) -> Void) {
        allTileRegions { completion($0.map { all in all.first { $0.id == id } }) }
    }

    /// Deletes a region, stopping its download first. Tiles that other regions use are kept.
    public func removeTileRegion(forId id: String, completion: @escaping (Result<Void, Error>) -> Void = { _ in }) {
        onMain {
            self.jobs[id]?.cancel()
            self.withPacks { packs in self.remove(packs.filter { Tag(pack: $0)?.id == id }, completion: completion) }
        }
    }

    /// Makes maps check this region for newer data the next time they show it online. Unchanged tiles are not downloaded again.
    public func invalidateTileRegion(forId id: String, completion: @escaping (Result<Void, Error>) -> Void = { _ in }) {
        withPacks { packs in
            self.each(packs.filter { Tag(pack: $0)?.id == id }, { pack, done in self.storage.invalidatePack(pack) { done($0) } }, completion: completion)
        }
    }

    // MARK: Helpers

    private func remove(_ packs: [MLNOfflinePack], completion: @escaping (Result<Void, Error>) -> Void) {
        each(packs, { pack, done in self.storage.removePack(pack) { done($0) } }, completion: completion)
    }

    private func each(_ packs: [MLNOfflinePack], _ step: @escaping (MLNOfflinePack, @escaping (Error?) -> Void) -> Void,
                      completion: @escaping (Result<Void, Error>) -> Void) {
        guard let first = packs.first else { return completion(.success(())) }
        step(first) { error in
            onMain {
                if let error { return completion(.failure(error)) }
                self.each(Array(packs.dropFirst()), step, completion: completion)
            }
        }
    }

    /// Our packs, once MapLibre has read them from disk.
    private func withPacks(_ body: @escaping ([MLNOfflinePack]) -> Void) {
        onMain {
            if let packs = self.storage.packs { return body(packs.filter { Tag(pack: $0) != nil }) }
            var observation: NSKeyValueObservation?
            observation = self.storage.observe(\.packs, options: [.new]) { storage, _ in
                onMain {
                    guard observation != nil, let packs = storage.packs else { return }
                    observation?.invalidate()
                    observation = nil
                    body(packs.filter { Tag(pack: $0) != nil })
                }
            }
        }
    }

    /// A pack's progress is unknown until asked for.
    private func refresh(_ packs: [MLNOfflinePack], completion: @escaping () -> Void) {
        var waiting = packs.filter { $0.state == .unknown || $0.state == .inactive }
        guard !waiting.isEmpty else { return completion() }
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: .MLNOfflinePackProgressChanged, object: nil, queue: .main) { note in
            guard token != nil, let pack = note.object as? MLNOfflinePack else { return }
            waiting.removeAll { $0 === pack }
            guard waiting.isEmpty else { return }
            token.map(NotificationCenter.default.removeObserver)
            token = nil
            completion()
        }
        waiting.forEach { $0.requestProgress() }
    }

    fileprivate static func tileRegion(id: String, packs: [MLNOfflinePack]) -> TileRegion {
        let total = PartStatus.combine(packs.map(PartStatus.init(pack:)))
        return TileRegion(id: id, completedResourceCount: total.completedResourceCount, requiredResourceCount: total.requiredResourceCount,
                          completedResourceSize: total.completedResourceSize, isComplete: packs.allSatisfy { $0.state == .complete },
                          metadata: packs.first.flatMap(Tag.init(pack:))?.metadata)
    }

    /// One running download. Styles load one after another, so each reuses the tiles the previous one stored.
    private final class Job: Cancelable {
        private let store: TileStore
        private let id: String
        private let options: TileRegionLoadOptions
        private let progress: (TileRegionLoadProgress) -> Void
        private let onError: (Error) -> Void
        private let completion: (Result<TileRegion, Error>) -> Void
        private var packs: [MLNOfflinePack] = []
        private var statuses: [PartStatus?] = []
        private var current = 0
        private var done = false
        private var observers: [NSObjectProtocol] = []

        init(store: TileStore, id: String, options: TileRegionLoadOptions, progress: @escaping (TileRegionLoadProgress) -> Void,
             onError: @escaping (Error) -> Void, completion: @escaping (Result<TileRegion, Error>) -> Void) {
            self.store = store
            self.id = id
            self.options = options
            self.progress = progress
            self.onError = onError
            self.completion = completion
        }

        func start() {
            guard !options.descriptors.isEmpty else { return finish(.failure(TileRegionError.other("descriptors are required"))) }
            let bounds = MLNCoordinateBounds(sw: options.southwest, ne: options.northeast)
            let wanted = options.descriptors.map {
                MLNTilePyramidOfflineRegion(styleURL: $0.options.styleURI.resolvedURL, bounds: bounds,
                                            fromZoomLevel: Double($0.options.zoomRange.lowerBound), toZoomLevel: Double($0.options.zoomRange.upperBound))
            }
            store.withPacks { [self] all in
                guard !done else { return }
                var mine = all.filter { Tag(pack: $0)?.id == id }
                // Keep the parts that already match, so an interrupted download continues.
                let kept: [MLNOfflinePack?] = wanted.map { region in
                    guard let i = mine.firstIndex(where: { Self.matches($0.region, region) && Tag(pack: $0)?.metadata == options.metadata }) else { return nil }
                    return mine.remove(at: i)
                }
                store.remove(mine) { [self] result in
                    if case .failure(let error) = result { return finish(.failure(error)) }
                    create(wanted, kept)
                }
            }
        }

        private func create(_ wanted: [MLNTilePyramidOfflineRegion], _ kept: [MLNOfflinePack?]) {
            guard !done else { return }
            let i = packs.count
            guard i < wanted.count else { return observe() }
            if let pack = kept[i] {
                packs.append(pack)
                return create(wanted, kept)
            }
            store.storage.addPack(for: wanted[i], withContext: Tag(id: id, metadata: options.metadata).data) { pack, error in
                onMain { [self] in
                    guard let pack else { return finish(.failure(error ?? TileRegionError.other("Can't create the region"))) }
                    packs.append(pack)
                    create(wanted, kept)
                }
            }
        }

        private func observe() {
            statuses = Array(repeating: nil, count: packs.count)
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: .MLNOfflinePackProgressChanged, object: nil, queue: .main) { [weak self] in self?.changed($0.object as? MLNOfflinePack) },
                center.addObserver(forName: .MLNOfflinePackError, object: nil, queue: .main) { [weak self] note in
                    guard let self, !self.done, self.current < self.packs.count, (note.object as? MLNOfflinePack) === self.packs[self.current] else { return }
                    self.onError((note.userInfo?[MLNOfflinePackUserInfoKey.error] as? Error) ?? TileRegionError.other("Download error"))
                },
                center.addObserver(forName: .MLNOfflinePackMaximumMapboxTilesReached, object: nil, queue: .main) { [weak self] _ in
                    self?.finish(.failure(TileRegionError.other("Tile limit reached")))
                },
            ]
            packs[0].resume()
        }

        private func changed(_ pack: MLNOfflinePack?) {
            guard !done, current < packs.count, let pack, pack === packs[current] else { return }
            let status = PartStatus(pack: pack)
            statuses[current] = status
            progress(PartStatus.combine(statuses))
            guard status.complete else { return }
            current += 1
            if current == packs.count { finish(.success(TileStore.tileRegion(id: id, packs: packs))) } else { packs[current].resume() }
        }

        func cancel() { onMain { self.finish(.failure(TileRegionError.canceled)) } }

        private func finish(_ result: Result<TileRegion, Error>) {
            guard !done else { return }
            done = true
            observers.forEach(NotificationCenter.default.removeObserver)
            packs.filter { $0.state == .active }.forEach { $0.suspend() }
            if store.jobs[id] === self { store.jobs[id] = nil }
            completion(result)
        }

        private static func matches(_ a: MLNOfflineRegion, _ b: MLNTilePyramidOfflineRegion) -> Bool {
            guard let a = a as? MLNTilePyramidOfflineRegion else { return false }
            func near(_ x: Double, _ y: Double) -> Bool { abs(x - y) < 1e-6 }
            return a.styleURL == b.styleURL && near(a.minimumZoomLevel, b.minimumZoomLevel) && near(a.maximumZoomLevel, b.maximumZoomLevel)
                && near(a.bounds.sw.latitude, b.bounds.sw.latitude) && near(a.bounds.sw.longitude, b.bounds.sw.longitude)
                && near(a.bounds.ne.latitude, b.bounds.ne.latitude) && near(a.bounds.ne.longitude, b.bounds.ne.longitude)
        }
    }
}

/// Offline settings, like MapboxMaps' `OfflineManager`, plus the map cache: maps keep recently viewed tiles on the
/// device by themselves (50 MB unless changed here), apart from the regions in `TileStore`.
public final class OfflineManager {
    public init() {}

    public func createTilesetDescriptor(for options: TilesetDescriptorOptions) -> TilesetDescriptor { TilesetDescriptor(options: options) }

    /// Size of the cache of recently viewed map data, in bytes. Set it at every launch. 0 turns the cache off.
    public func setMaximumAmbientCacheSize(_ bytes: UInt, completion: @escaping (Error?) -> Void = { _ in }) {
        onMain { MLNOfflineStorage.shared.setMaximumAmbientCacheSize(bytes) { error in onMain { completion(error) } } }
    }

    /// Empties the cache. Downloaded regions stay.
    public func clearAmbientCache(completion: @escaping (Error?) -> Void = { _ in }) {
        onMain { MLNOfflineStorage.shared.clearAmbientCache { error in onMain { completion(error) } } }
    }

    /// Makes maps check cached data with the server before using it again.
    public func invalidateAmbientCache(completion: @escaping (Error?) -> Void = { _ in }) {
        onMain { MLNOfflineStorage.shared.invalidateAmbientCache { error in onMain { completion(error) } } }
    }
}

/// What we store with each MapLibre pack: the region id it belongs to and the app's metadata.
private struct Tag: Codable {
    var id: String
    var metadata: String?
    enum CodingKeys: String, CodingKey { case id = "mapstrixRegion", metadata }

    init(id: String, metadata: String?) { (self.id, self.metadata) = (id, metadata) }
    init?(pack: MLNOfflinePack) {
        guard pack.state != .invalid, let tag = try? JSONDecoder().decode(Tag.self, from: pack.context) else { return nil }
        self = tag
    }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}

private extension PartStatus {
    init(pack: MLNOfflinePack) {
        let p = pack.progress
        self.init(completed: p.countOfResourcesCompleted, required: p.countOfResourcesExpected, size: p.countOfBytesCompleted,
                  tileSize: p.countOfTileBytesCompleted, precise: p.maximumResourcesExpected == p.countOfResourcesExpected, complete: pack.state == .complete)
    }
}

private func onMain(_ block: @escaping () -> Void) {
    if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
}
#endif
