import CoreLocation
import Foundation
import Observation

public struct CityID: Hashable, Codable, Sendable {
    public let countryCode: String
    public let entityID: String
    public let administrativeArea: String?
    public let locality: String
    public init?(countryCode: String, entityID: String, administrativeArea: String?, locality: String) {
        guard !countryCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !entityID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !locality.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.countryCode = countryCode
        self.entityID = entityID
        self.administrativeArea = countryCode == "CN"
            ? administrativeArea.map { Self.withoutCNSuffix($0, suffixes: "省市") } : administrativeArea
        self.locality = countryCode == "CN" ? Self.withoutCNSuffix(locality, suffixes: "市") : locality
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.countryCode == rhs.countryCode && lhs.entityID == rhs.entityID
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(countryCode)
        hasher.combine(entityID)
    }
    private static func withoutCNSuffix(_ name: String, suffixes: String) -> String {
        guard name.count > 1, let last = name.last, suffixes.contains(last) else { return name }
        return String(name.dropLast())
    }
    public var regionLabel: String { [administrativeArea, countryCode].compactMap { $0 }.joined(separator: " · ") }
    public var sortKey: String { "\(locality)\u{0}\(countryCode)\u{0}\(administrativeArea ?? "")\u{0}\(entityID)" }
}

public struct CityDataVersion: Codable, Equatable, Sendable {
    public let format: Int
    public let rule: String
    public let digest: String
    public init(format: Int, rule: String, digest: String) {
        self.format = format
        self.rule = rule
        self.digest = digest
    }
}

public struct CityCatalog: Sendable {
    public let version: CityDataVersion
    public let cities: [CityID]
    public init(version: CityDataVersion, cities: [CityID]) {
        self.version = version
        self.cities = cities
    }
}

public struct CityCache {
    public private(set) var entries: [Coordinate: CityID] = [:]
    public private(set) var warning: String?
    private let url: URL
    private var dataVersion: CityDataVersion?
    private struct Entry: Codable {
        let latitude: Double
        let longitude: Double
        let countryCode: String
        let entityID: String
    }
    private struct Document: Codable {
        let version: Int
        let dataVersion: CityDataVersion
        let entries: [Entry]
    }
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoFootprints/cities-v2.json")
    }
    public init(url: URL = Self.defaultURL) { self.url = url }
    public mutating func load(_ catalog: CityCatalog) {
        guard dataVersion != catalog.version else { return }
        entries = [:]
        dataVersion = catalog.version
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
            guard document.version == 2, document.dataVersion == catalog.version else { return }
            let cities = Dictionary(catalog.cities.map { ($0, $0) }, uniquingKeysWith: { first, _ in first })
            for entry in document.entries {
                guard CLLocationCoordinate2DIsValid(.init(latitude: entry.latitude, longitude: entry.longitude)),
                      let key = CityID(countryCode: entry.countryCode, entityID: entry.entityID,
                                       administrativeArea: nil, locality: "cache"),
                      let city = cities[key] else { throw CocoaError(.fileReadCorruptFile) }
                entries[Coordinate(latitude: entry.latitude, longitude: entry.longitude)] = city
            }
        } catch {
            entries = [:]
            warning = "城市缓存无法读取，已重新识别。"
        }
    }
    public mutating func store(_ city: CityID, for coordinate: Coordinate) throws {
        guard let dataVersion else { throw CocoaError(.fileWriteUnknown) }
        entries[coordinate] = city
        let records = entries.map { Entry(latitude: $0.key.latitude, longitude: $0.key.longitude,
                                           countryCode: $0.value.countryCode, entityID: $0.value.entityID) }
            .sorted { ($0.latitude, $0.longitude) < ($1.latitude, $1.longitude) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Document(version: 2, dataVersion: dataVersion, entries: records))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        warning = nil
    }
}

public enum CityQueryFailure: Error, Equatable, Sendable {
    case unavailable, unresolved
}

@MainActor
public protocol CityQuerying: AnyObject {
    func catalog() async throws -> CityCatalog
    func city(at coordinate: Coordinate) async throws -> CityID
    func manualDirectory() async throws -> [ManualCityID: CityChoice]
    func cancel()
}

public extension CityQuerying {
    func manualDirectory() async throws -> [ManualCityID: CityChoice] { throw CityQueryFailure.unavailable }
}

public struct CityProgress: Sendable {
    public var located = 0
    public var recognized = 0
    public var uniqueCoordinates = 0
    public var unresolved: Int { located - recognized }
}

@Observable @MainActor
public final class CityResolver {
    public private(set) var places: [Coordinate: CityID] = [:]
    public private(set) var progress = CityProgress()
    public private(set) var isWorking = false
    public private(set) var pauseReason: CityQueryFailure?
    public private(set) var cacheWarning: String?
    public private(set) var foreground = false
    public private(set) var manualDirectory: [ManualCityID: CityChoice] = [:]
    public private(set) var directoryUnavailable = false
    private var cache: CityCache
    private let query: any CityQuerying
    private var coordinates: [Coordinate] = []
    private var coordinateCounts: [Coordinate: Int] = [:]
    private var attempted = Set<Coordinate>()
    private var worker: Task<Void, Never>?

    public init(cache: CityCache = CityCache(), query: any CityQuerying = OfflineCityQuery()) {
        self.cache = cache
        self.query = query
        cacheWarning = cache.warning
    }
    public func update(_ assets: [AssetMetadata]) {
        cancelWorker()
        var counts: [Coordinate: Int] = [:]
        var ordered: [Coordinate] = []
        for asset in assets {
            guard let point = asset.coordinate else { continue }
            if counts[point] == nil { ordered.append(point) }
            counts[point, default: 0] += 1
        }
        coordinates = ordered
        coordinateCounts = counts
        attempted.formIntersection(Set(ordered))
        places = cache.entries.filter { counts[$0.key] != nil }
        updateProgress()
        startIfNeeded()
    }
    public func setForeground(_ active: Bool) {
        foreground = active
        if active { startIfNeeded() } else { cancelWorker() }
    }
    public func retry() {
        attempted = []
        pauseReason = nil
        startIfNeeded()
    }
    public func loadManualDirectory() async {
        guard manualDirectory.isEmpty else { return }
        do {
            let loaded = try await query.manualDirectory()
            try Task.checkCancellation()
            manualDirectory = loaded
            directoryUnavailable = false
        } catch {
            if !Task.isCancelled { directoryUnavailable = true }
        }
    }
    private func cancelWorker() {
        worker?.cancel()
        query.cancel()
    }
    private func updateProgress() {
        progress = CityProgress(located: coordinateCounts.values.reduce(0, +),
                                recognized: places.keys.reduce(0) { $0 + (coordinateCounts[$1] ?? 0) },
                                uniqueCoordinates: coordinates.count)
    }
    private func startIfNeeded() {
        guard worker == nil, foreground, pauseReason == nil,
              coordinates.contains(where: { places[$0] == nil && !attempted.contains($0) }) else { return }
        isWorking = true
        worker = Task { [weak self] in await self?.run() }
    }
    private func run() async {
        do {
            let catalog = try await query.catalog()
            try Task.checkCancellation()
            cache.load(catalog)
            cacheWarning = cache.warning
            places = cache.entries.filter { coordinateCounts[$0.key] != nil }
            updateProgress()
        } catch {
            if !Task.isCancelled { pauseReason = .unavailable }
        }
        while !Task.isCancelled, foreground, pauseReason == nil,
              let point = coordinates.first(where: { places[$0] == nil && !attempted.contains($0) }) {
            do {
                let city = try await query.city(at: point)
                guard !Task.isCancelled, coordinateCounts[point] != nil else { break }
                do {
                    try cache.store(city, for: point)
                    cacheWarning = cache.warning
                } catch {
                    cacheWarning = "城市缓存保存失败；本次识别仍可浏览，下次启动可能需要重新识别。"
                }
                places[point] = city
                updateProgress()
            } catch {
                guard !Task.isCancelled else { break }
                attempted.insert(point)
                if error as? CityQueryFailure != .unresolved { pauseReason = .unavailable }
            }
            // Let cancellation and foreground changes run even for a warm local query.
            await Task.yield()
        }
        worker = nil
        isWorking = false
        startIfNeeded()
    }
}

@MainActor
public final class OfflineCityQuery: CityQuerying {
    private let url: URL?
    private var store: CityBoundaryStore?
    public init(url: URL? = Bundle.main.url(forResource: "cities", withExtension: "sqlite")) { self.url = url }
    public func catalog() async throws -> CityCatalog {
        if store == nil {
            guard let url else { throw CityQueryFailure.unavailable }
            store = try CityBoundaryStore(url: url)
        }
        return try await store!.catalog()
    }
    public func city(at coordinate: Coordinate) async throws -> CityID {
        _ = try await catalog()
        return try await store!.city(at: coordinate)
    }
    public func manualDirectory() async throws -> [ManualCityID: CityChoice] {
        _ = try await catalog()
        return try await store!.manualDirectory()
    }
    public func cancel() {}
}
