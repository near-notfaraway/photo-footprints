import Foundation
import Photos
import Testing
@testable import PhotoFootprintsCore

@MainActor
struct CityRecognitionTests {
    private let a = CityID(countryCode: "CN", entityID: "wd:Q4970", administrativeArea: "浙江", locality: "杭州")!
    private let p = Coordinate(latitude: 30.25, longitude: 120.15)
    private let q = Coordinate(latitude: 30.2500000001, longitude: 120.15)
    private let version = CityDataVersion(format: 1, rule: "outermost-city-v1", digest: "test-data")

    @Test func exactCacheRoundTripsWithoutMergingNearbyCoordinates() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cache = loadedCache(url)
        try cache.store(a, for: p)
        let restored = loadedCache(url)
        #expect(restored.entries[p] == a)
        #expect(restored.entries[q] == nil)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(object["version"] as? Int == 2)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        #expect(!text.contains("locality"))
        #expect(!text.contains("administrativeArea"))
        #expect(!text.contains("assetIDs"))
    }

    @Test func cityDisplayChangesMustNotChangeGroupingIdentity() {
        let renamed = CityID(countryCode: "CN", entityID: a.entityID, administrativeArea: "其他省", locality: "新名称")!
        #expect(a == renamed)
        #expect(Set([a, renamed]).count == 1)
        #expect(a != CityID(countryCode: "CN", entityID: "gers:other", administrativeArea: "浙江", locality: "杭州"))
        #expect(a != CityID(countryCode: "US", entityID: a.entityID, administrativeArea: "浙江", locality: "杭州"))
    }

    @Test func cacheDisplayComesFromCurrentPackageAndVersionChangesRequery() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cache = loadedCache(url)
        try cache.store(a, for: p)
        let renamed = CityID(countryCode: "CN", entityID: a.entityID, administrativeArea: nil, locality: "新名称")!
        var restored = CityCache(url: url)
        restored.load(CityCatalog(version: version, cities: [renamed]))
        #expect(restored.entries[p]?.locality == "新名称")
        for changed in [CityDataVersion(format: 1, rule: "new", digest: version.digest),
                        CityDataVersion(format: 1, rule: version.rule, digest: "new")] {
            restored.load(CityCatalog(version: changed, cities: [a]))
            #expect(restored.entries.isEmpty)
        }
    }

    @Test func oldCacheIsNotReadOrOverwritten() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = url.deletingLastPathComponent().appendingPathComponent("cities-v1.json")
        let bytes = Data(#"{"version":1,"entries":[]}"#.utf8)
        try bytes.write(to: old)
        var cache = loadedCache(url)
        #expect(cache.entries.isEmpty)
        try cache.store(a, for: p)
        #expect(try Data(contentsOf: old) == bytes)
        #expect(CityCache.defaultURL.lastPathComponent == "cities-v2.json")
    }

    @Test func corruptCacheRebuildsAndAtomicWriteFailurePreservesInMemorySuccess() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        #expect(loadedCache(url).warning != nil)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var cache = loadedCache(url)
        #expect(throws: (any Error).self) { try cache.store(a, for: p) }
        #expect(cache.entries[p] == a)
    }

    @Test func recognitionDeduplicatesCoordinatesSeriallyAndCountsAssetsTruthfully() async {
        await withResolver { resolver, query in
            resolver.update([record("one", p), record("two", p), record("near", q), record("none", nil)])
            #expect(resolver.progress.located == 3)
            resolver.setForeground(true)
            #expect(await eventually { resolver.progress.recognized == 3 && !resolver.isWorking })
            #expect(query.calls == [p, q])
            #expect(query.maxConcurrent == 1)
            #expect(resolver.progress.uniqueCoordinates == 2)
        }
    }

    @Test func backgroundCancelsAndImmediateForegroundReturnNeverOverlaps() async {
        await withResolver { resolver, query in
            resolver.update([record("one", p), record("two", q)])
            resolver.setForeground(true)
            #expect(await eventually { query.concurrent == 1 })
            resolver.setForeground(false)
            resolver.setForeground(true)
            #expect(await eventually { resolver.progress.recognized == 2 && !resolver.isWorking })
            #expect(query.maxConcurrent == 1)
            #expect(query.calls == [p, p, q])
        }
    }

    @Test func replacingAssetsCancelsObsoleteCoordinateBeforeCaching() async {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let query = SyntheticCityQuery(catalog: catalog)
        let resolver = CityResolver(cache: loadedCache(url), query: query)
        resolver.update([record("old", p)])
        resolver.setForeground(true)
        #expect(await eventually { query.concurrent == 1 })
        resolver.update([record("new", q)])
        #expect(await eventually { resolver.progress.recognized == 1 && !resolver.isWorking })
        #expect(loadedCache(url).entries[p] == nil)
        #expect(query.maxConcurrent == 1)
    }

    @Test func unreadablePackagePausesAndRetryResumes() async {
        await withResolver { resolver, query in
            query.failure = .unavailable
            resolver.update([record("one", p), record("two", q)])
            resolver.setForeground(true)
            #expect(await eventually { resolver.pauseReason == .unavailable && !resolver.isWorking })
            #expect(query.calls.count == 1)
            #expect(resolver.places.isEmpty)
            query.failure = nil
            resolver.retry()
            #expect(await eventually { resolver.progress.recognized == 2 && !resolver.isWorking })
        }
    }

    @Test func unresolvedCityDoesNotBlockTimeBrowseAndCanRetryWithoutBusyLoop() async {
        await withResolver { resolver, query in
            query.failure = .unresolved
            let assets = [record("one", p)]
            resolver.update(assets)
            resolver.setForeground(true)
            #expect(await eventually { query.calls.count == 1 && !resolver.isWorking })
            #expect(resolver.pauseReason == nil)
            #expect(resolver.places.isEmpty)
            let browse = BrowseSnapshot(assets: assets, places: resolver.places,
                                        state: BrowsingState(), clock: BrowseClock(timeZone: .gmt))
            #expect(browse.visibleAssets.count == 1)
            query.failure = nil
            resolver.retry()
            #expect(await eventually { resolver.progress.recognized == 1 && !resolver.isWorking })
        }
    }

    @Test func cacheHitNeedsNoQueryAndOfflineForegroundStillProcessesMisses() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var cache = loadedCache(url)
        try cache.store(a, for: p)
        let query = SyntheticCityQuery(catalog: catalog)
        let resolver = CityResolver(cache: loadedCache(url), query: query)
        resolver.update([record("one", p), record("two", q)])
        #expect(resolver.progress.recognized == 1)
        resolver.setForeground(true)
        #expect(await eventually { resolver.progress.recognized == 2 && !resolver.isWorking })
        #expect(query.calls == [q])
        resolver.update([])
        #expect(resolver.progress.located == 0)
    }

    private var catalog: CityCatalog { CityCatalog(version: version, cities: [a]) }
    private func loadedCache(_ url: URL) -> CityCache {
        var cache = CityCache(url: url)
        cache.load(catalog)
        return cache
    }
    private func withResolver(_ body: (CityResolver, SyntheticCityQuery) async -> Void) async {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let query = SyntheticCityQuery(catalog: catalog)
        await body(CityResolver(cache: loadedCache(url), query: query), query)
    }
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("city-test-\(UUID().uuidString)/cities-v2.json")
    }
    private func record(_ id: String, _ point: Coordinate?) -> AssetMetadata {
        AssetMetadata(id: id, mediaType: .image, capturedAt: nil,
                      coordinate: point.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
                      pixelWidth: 100, pixelHeight: 100, duration: 0)!
    }
    private func eventually(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<300 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return predicate()
    }
}

@MainActor
private final class SyntheticCityQuery: CityQuerying {
    let data: CityCatalog
    var failure: CityQueryFailure?
    var calls: [Coordinate] = []
    var concurrent = 0
    var maxConcurrent = 0
    init(catalog: CityCatalog) { data = catalog }
    func catalog() async throws -> CityCatalog { data }
    func city(at coordinate: Coordinate) async throws -> CityID {
        calls.append(coordinate)
        concurrent += 1
        maxConcurrent = max(maxConcurrent, concurrent)
        defer { concurrent -= 1 }
        try await Task.sleep(for: .milliseconds(15))
        if let failure { throw failure }
        return data.cities[0]
    }
    func cancel() {}
}
