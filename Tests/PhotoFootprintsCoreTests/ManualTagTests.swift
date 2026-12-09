import Foundation
import Testing
@testable import PhotoFootprintsCore

@MainActor
struct ManualTagTests {
    private let city = CityID(countryCode: "CN", entityID: "wd:test", administrativeArea: "广东", locality: "广州")!
    private let point = Coordinate(latitude: 23, longitude: 113)
    private let day = Day(2026, 9, 5)

    @Test func persistsIndependentEditsAndReopensWithoutChangingOriginals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("manual-tags-v1.json")
        let store = ManualTagStore(url: url)
        let asset = photo("a")
        let identity = ManualCityID(city)
        let catalog = [identity: CityChoice(city: city, coordinate: point)]
        try store.save(asset: asset, recognizedCity: nil, directory: catalog, day: .set(day), city: .set(identity))
        let reopened = ManualTagStore(url: url)
        #expect(reopened.entries[asset.id] == ManualTag(day: day, city: identity))
        #expect(!String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("广州"))
        let original = photo("a", date: Date(timeIntervalSince1970: 1_788_600_000))
        #expect(throws: ManualTagError.originalAvailable) {
            try reopened.save(asset: original, recognizedCity: city, directory: catalog, day: .set(day), city: .clear)
        }
        #expect(reopened.entries[asset.id]?.city == identity)
        try reopened.save(asset: original, recognizedCity: city, directory: [:], day: .clear, city: .keep)
        #expect(ManualTagStore(url: url).entries[asset.id] == ManualTag(day: nil, city: identity))
        try reopened.save(asset: original, recognizedCity: city, directory: [:], day: .keep, city: .clear)
        #expect(ManualTagStore(url: url).entries.isEmpty)
    }

    @Test func corruptDocumentAndFailedWriteDoNotPublishEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("original")
        let bad = Data(#"{"version":2,"entries":{}}"#.utf8)
        try bad.write(to: url)
        let corrupt = ManualTagStore(url: url)
        #expect(corrupt.readError != nil)
        #expect(throws: ManualTagError.unreadable) {
            try corrupt.save(asset: photo("a"), recognizedCity: nil, directory: [:], day: .set(day), city: .keep)
        }
        #expect(try Data(contentsOf: url) == bad)
        let blocked = ManualTagStore(url: url.appendingPathComponent("blocked"))
        #expect(throws: (any Error).self) {
            try blocked.save(asset: photo("a"), recognizedCity: nil, directory: [:], day: .set(day), city: .keep)
        }
        #expect(blocked.entries.isEmpty)
    }

    @Test func dateOnlyStaysOnCivilDayAndTimedCityWithoutGPSFormsRoute() {
        let clock = BrowseClock(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let identity = ManualCityID(city)
        let catalog = [identity: CityChoice(city: city, coordinate: point)]
        let time = clock.date(day)!.addingTimeInterval(3600)
        let assets = [photo("only-day"), photo("timed", date: time), photo("unknown")]
        let entries = ["only-day": ManualTag(day: day, city: identity), "timed": ManualTag(day: nil, city: identity)]
        var state = BrowsingState()
        state.selectTime(.range(day, day))
        state.toggleRoute()
        let result = BrowseSnapshot(assets: assets, places: [:], state: state, clock: clock, tags: entries, directory: catalog)
        #expect(result.visibleAssets.map(\.id) == ["timed", "only-day"])
        #expect(result.stops.flatMap(\.assetIDs) == ["timed"])
        #expect(result.mapCities.first?.coordinate == point)
        #expect(result.visits(for: city).first?.count == 2)
        #expect(result.unknownCount(for: nil) == 1)
        let reversedZone = BrowseClock(timeZone: TimeZone(identifier: "Pacific/Kiritimati")!)
        let shifted = BrowseSnapshot(assets: assets, places: [:], state: state, clock: reversedZone, tags: entries, directory: catalog)
        #expect(shifted.details["only-day"]?.day == day)
    }

    @Test func originalsTakePriorityAndUnlistedTagsDoNotBecomeEffective() {
        let clock = BrowseClock(timeZone: .gmt)
        let other = CityID(countryCode: "CN", entityID: "wd:other", administrativeArea: "广东", locality: "东莞")!
        let identity = ManualCityID(city)
        let otherIdentity = ManualCityID(other)
        let captured = clock.date(day)!
        let gps = Coordinate(latitude: 23.13, longitude: 113.26)
        let recorded = AssetMetadata(id: "recorded", mediaType: .image, capturedAt: captured,
                                     coordinate: .init(latitude: gps.latitude, longitude: gps.longitude),
                                     pixelWidth: 20, pixelHeight: 20, duration: 0)!
        let manual = photo("manual", date: captured.addingTimeInterval(-10))
        let tags = ["recorded": ManualTag(day: Day(2025, 1, 1), city: otherIdentity),
                    "manual": ManualTag(day: nil, city: identity),
                    "stale": ManualTag(day: nil, city: otherIdentity)]
        let result = BrowseSnapshot(assets: [recorded, manual, photo("stale")], places: [gps: city],
                                    state: BrowsingState(), clock: clock, tags: tags,
                                    directory: [identity: CityChoice(city: city, coordinate: point)])
        #expect(result.details["recorded"]?.day == day)
        #expect(result.details["recorded"]?.city == city)
        #expect(result.details["recorded"]?.manualDay == false)
        #expect(result.details["recorded"]?.manualCity == false)
        #expect(result.details["stale"]?.city == nil)
        #expect(result.mapCities.first?.coordinate == gps)
        #expect(result.mapCities.first?.count == 2)
    }

    private func photo(_ id: String, date: Date? = nil) -> AssetMetadata {
        AssetMetadata(id: id, mediaType: .image, capturedAt: date, coordinate: nil,
                      pixelWidth: 20, pixelHeight: 20, duration: 0)!
    }
}
