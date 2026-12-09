import CoreLocation
import Foundation
import Photos
import Testing
@testable import PhotoFootprintsCore

struct BrowsingTests {
    private let clock = BrowseClock(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
    private let a = CityID(countryCode: "CN", entityID: "wd:Q4970", administrativeArea: "浙江", locality: "杭州")!
    private let b = CityID(countryCode: "CN", entityID: "wd:Q8686", administrativeArea: "上海", locality: "上海")!
    private let p = Coordinate(latitude: 30.25, longitude: 120.15)
    private let q = Coordinate(latitude: 31.23, longitude: 121.47)

    @Test func unknownLocationFiltersPhotosWithoutRemovingMapCities() {
        let day = Day(2025, 1, 1)
        let records = [asset("mapped", date(day), p), asset("noGPS", date(day), nil),
                       asset("unmatched", date(day), Coordinate(latitude: 20, longitude: 100)),
                       asset("outOfRange", nil, nil)]
        var state = BrowsingState()
        state.selectTime(.range(day, day))
        state.selectCity(a)
        state.toggleRoute()
        state.selectUnknownLocation()
        let result = snapshot(records, state)
        #expect(result.visibleAssets.map(\.id) == ["noGPS", "unmatched"])
        #expect(result.mapCities.map(\.cityID) == [a])
        #expect(!state.routeVisible)
        state.selectCity(a)
        #expect(snapshot(records, state).visibleAssets.map(\.id) == ["mapped"])
    }

    @Test func inclusiveSpringAndFallDSTUseNextCalendarDay() throws {
        for (day, hours) in [(Day(2025, 3, 9), 23.0), (Day(2025, 11, 2), 25.0)] {
            let interval = try #require(clock.interval(start: day, end: day))
            #expect(interval.duration == hours * 3600)
            var state = BrowsingState()
            state.selectTime(.range(day, day))
            let records = [asset("first", interval.start, p),
                           asset("last", interval.end.addingTimeInterval(-0.001), q),
                           asset("next", interval.end, q), asset("unknown", nil, p)]
            #expect(snapshot(records, state).visibleAssets.map(\.id) == ["first", "last"])
        }
    }

    @Test func timezoneChangesDayAndInvalidDatesHaveNoInterval() {
        let instant = ISO8601DateFormatter().date(from: "2025-01-01T01:00:00Z")!
        #expect(clock.day(instant) == Day(2024, 12, 31))
        #expect(BrowseClock(timeZone: .gmt).day(instant) == Day(2025, 1, 1))
        #expect(clock.interval(start: Day(2025, 2, 30), end: Day(2025, 3, 1)) == nil)
        #expect(clock.interval(start: Day(2025, 3, 2), end: Day(2025, 3, 1)) == nil)
    }

    @Test func knownConsecutiveDaysMergeAcrossYearsButMissingDaySplits() throws {
        let records = [asset("one", date(Day(2024, 12, 31)), p),
                       asset("two", date(Day(2025, 1, 1)), p, type: .video),
                       asset("three", date(Day(2025, 1, 3)), p),
                       asset("unknown", nil, p)]
        let visits = snapshot(records).visits(for: a)
        #expect(visits.count == 2)
        let first = try #require(visits.first)
        #expect(first.start == Day(2024, 12, 31))
        #expect(first.end == Day(2025, 1, 1))
        #expect(first.count == 2)
        #expect(snapshot(records).unknownCount(for: a) == 1)
    }

    @Test func monthNavigationDoesNotFilterAndWholeMonthIsExplicit() {
        var state = BrowsingState()
        state.browse(YearMonth(2024, 12))
        #expect(state.timeSelection == .all)
        state.browse(state.displayedMonth.shifted(by: 1))
        #expect(state.displayedMonth == YearMonth(2025, 1))
        state.selectWholeMonth(clock: clock)
        #expect(state.timeSelection == .range(Day(2025, 1, 1), Day(2025, 1, 31)))
    }

    @Test func firstDayFiltersImmediatelyAndInvalidEndPreservesDraft() {
        var state = BrowsingState()
        state.selectTime(.range(Day(2025, 1, 1), Day(2025, 1, 31)))
        state.toggleRoute()
        state.selectDay(Day(2025, 1, 10))
        #expect(state.timeSelection == .range(Day(2025, 1, 10), Day(2025, 1, 10)))
        #expect(!state.routeVisible)
        #expect(state.rangeDraftStart == Day(2025, 1, 10))
        state.selectDay(Day(2025, 1, 9))
        #expect(state.rangeDraftStart == Day(2025, 1, 10))
        #expect(state.rangeError != nil)
        state.browse(YearMonth(2025, 2))
        state.selectDay(Day(2025, 2, 2))
        #expect(state.timeSelection == .range(Day(2025, 1, 10), Day(2025, 2, 2)))
        #expect(state.rangeDraftStart == nil)
    }

    @Test func cityAndTimeIntersectAndIndependentClearsPreserveOtherFilter() {
        let day = Day(2025, 1, 1)
        let records = [asset("a", date(day), p), asset("b", date(day), q),
                       asset("later", date(Day(2025, 2, 1)), p), asset("unknown", nil, p)]
        var state = BrowsingState()
        state.selectCity(a)
        state.selectTime(.range(day, day))
        #expect(snapshot(records, state).visibleAssets.map(\.id) == ["a"])
        #expect(snapshot(records, state).mapCities.count == 2)
        state.clearCity()
        #expect(state.timeSelection == .range(day, day))
        #expect(snapshot(records, state).visibleAssets.count == 2)
        state.selectCity(a)
        state.clearTime()
        #expect(state.selectedCityID == a)
        #expect(snapshot(records, state).visibleAssets.count == 3)
        state.selectTime(.unknown)
        #expect(state.selectedCityID == nil)
        #expect(snapshot(records, state).visibleAssets.map(\.id) == ["unknown"])
    }

    @Test func emptyIntersectionDoesNotAutoChangeCityOrKeepOutOfRangeMapCities() {
        var state = BrowsingState()
        state.selectCity(a)
        state.selectTime(.range(Day(2025, 2, 1), Day(2025, 2, 1)))
        let result = snapshot([asset("a", date(Day(2025, 1, 1)), p)], state)
        #expect(result.visibleAssets.isEmpty)
        #expect(result.mapCities.isEmpty)
        #expect(state.selectedCityID == a)
    }

    @Test func representativeUsesEarliestKnownCurrentResourceAndIsStableAgainstTimeFilter() throws {
        let records = [asset("unknown-a", nil, q), asset("late", date(Day(2025, 2, 1)), q),
                       asset("early", date(Day(2025, 1, 1)), p)]
        let places = [p: a, q: a]
        var state = BrowsingState()
        state.selectTime(.range(Day(2025, 2, 1), Day(2025, 2, 1)))
        let result = BrowseSnapshot(assets: records, places: places, state: state, clock: clock)
        #expect(try #require(result.mapCities.first).coordinate == p)
        let removed = BrowseSnapshot(assets: Array(records.prefix(2)), places: places, state: state, clock: clock)
        #expect(try #require(removed.mapCities.first).coordinate == q)
        let fallback = BrowseSnapshot(assets: [asset("z", nil, p), asset("a", nil, q)],
                                      places: places, state: BrowsingState(), clock: clock)
        #expect(try #require(fallback.mapCities.first).coordinate == q)
    }

    @Test func routePreservesABAAndStableTiesIgnoresCityAndMissingMetadata() throws {
        let day = Day(2025, 1, 1)
        let first = date(day)
        let records = [asset("b", first, p), asset("a", first, p),
                       asset("c", first.addingTimeInterval(1), q),
                       asset("d", first.addingTimeInterval(2), p),
                       asset("unknown", nil, p), asset("unlocated", first, nil),
                       asset("unrecognized", first, Coordinate(latitude: 0, longitude: 0))]
        var state = BrowsingState()
        state.selectTime(.range(day, day))
        state.selectCity(a)
        state.toggleRoute()
        let result = snapshot(records, state)
        #expect(result.stops.map(\.cityID) == [a, b, a])
        #expect(result.stops.map(\.assetIDs) == [["a", "b"], ["c"], ["d"]])
        #expect(result.stops.map(\.number) == [1, 2, 3])
        let second = try #require(result.stops.dropFirst().first)
        state.selectStop(second)
        #expect(state.selectedCityID == a)
        #expect(snapshot(records, state).visibleAssets.map(\.id) == ["c"])
        state.clearStop()
        #expect(snapshot(records, state).visibleAssets.map(\.id) == ["a", "b", "d"])
        state.selectStop(try #require(result.stops.last))
        #expect(snapshot(records, state).visibleAssets.map(\.id) == ["d"])
        state.clearTime()
        #expect(state.selectedStop == nil)
        #expect(!state.routeVisible)
        #expect(state.selectedCityID == a)
    }

    @Test func routeRequiresCompletedRangeAndCityIdentityUsesCountryAndEntity() {
        var state = BrowsingState()
        state.toggleRoute()
        #expect(!state.routeVisible)
        state.selectDay(Day(2025, 1, 1))
        state.toggleRoute()
        #expect(!state.routeVisible)
        #expect(a != CityID(countryCode: "US", entityID: a.entityID, administrativeArea: "浙江", locality: "杭州"))
        #expect(a != CityID(countryCode: "CN", entityID: "gers:other", administrativeArea: "其他", locality: "杭州"))
        #expect(CityID(countryCode: "", entityID: a.entityID, administrativeArea: "省", locality: "市") == nil)
        #expect(CityID(countryCode: "CN", entityID: a.entityID, administrativeArea: "省", locality: "") == nil)
        #expect(CityID(countryCode: "CN", entityID: "", administrativeArea: nil, locality: "市") == nil)
    }

    @Test func yearChoicesComeFromKnownLibraryDatesAndOnePointHasOneStop() {
        let records = [asset("old", date(Day(2013, 1, 1)), p),
                       asset("new", date(Day(2026, 12, 1)), q),
                       asset("unknown", nil, p)]
        var state = BrowsingState()
        #expect(snapshot(records, state).years == [2013, 2026])
        state.selectTime(.range(Day(2026, 12, 1), Day(2026, 12, 1)))
        state.toggleRoute()
        #expect(snapshot(records, state).stops.count == 1)
        state.selectTime(.range(Day(2025, 1, 1), Day(2025, 1, 1)))
        state.toggleRoute()
        #expect(snapshot(records, state).stops.isEmpty)
    }

    @Test func refreshDeletingCityClearsSelectionWithoutChangingTime() {
        let day = Day(2025, 1, 1)
        var state = BrowsingState()
        state.selectCity(a)
        state.selectTime(.range(day, day))
        let refreshed = snapshot([asset("remaining", date(day), q)], state)
        state.reconcile(with: refreshed)
        #expect(state.selectedCityID == nil)
        #expect(state.timeSelection == .range(day, day))
        #expect(snapshot([asset("remaining", date(day), q)], state).visibleAssets.map(\.id) == ["remaining"])
    }

    @Test func refreshDeletingStopOrNewIntermediateCityClearsStaleStopButKeepsCityAndTime() throws {
        let day = Day(2025, 1, 1)
        let date = date(day)
        let unrecognized = Coordinate(latitude: 35, longitude: 135)
        let c = CityID(countryCode: "JP", entityID: "wd:Q34600", administrativeArea: "京都", locality: "京都")!
        let records = [asset("one", date, p), asset("middle", date.addingTimeInterval(1), unrecognized),
                       asset("two", date.addingTimeInterval(2), p), asset("last", date.addingTimeInterval(3), q)]
        var state = BrowsingState()
        state.selectTime(.range(day, day))
        state.selectCity(b)
        state.toggleRoute()
        let old = snapshot(records, state)
        state.selectStop(try #require(old.stops.first))
        state.reconcile(with: old)
        #expect(state.selectedStop?.assetIDs == ["one", "two"])
        let recognized = BrowseSnapshot(assets: records, places: [p: a, q: b, unrecognized: c],
                                       state: state, clock: clock)
        state.reconcile(with: recognized)
        #expect(state.selectedStop == nil)
        #expect(state.selectedCityID == b)
        #expect(state.timeSelection == .range(day, day))
        let current = snapshot(records, state)
        state.selectStop(try #require(current.stops.last))
        let removed = snapshot(Array(records.dropLast()), state)
        state.reconcile(with: removed)
        #expect(state.selectedStop == nil)
        #expect(state.selectedCityID == nil)
        #expect(state.timeSelection == .range(day, day))
    }

    @Test func verifiedCNOfficialNameVariantsShareCityVisitAndRouteStop() throws {
        let short = CityID(countryCode: "CN", entityID: "wd:Q16572", administrativeArea: "广东", locality: "广州")!
        let official = CityID(countryCode: "CN", entityID: "wd:Q16572", administrativeArea: "广东省", locality: "广州市")!
        let first = Day(2025, 1, 1)
        let second = Day(2025, 1, 2)
        let records = [asset("one", date(first), p), asset("two", date(second), q, type: .video)]
        var state = BrowsingState()
        state.selectTime(.range(first, second))
        state.toggleRoute()
        let result = BrowseSnapshot(assets: records, places: [p: short, q: official], state: state, clock: clock)
        #expect(result.allCities.count == 1)
        #expect(result.mapCities.count == 1)
        #expect(try #require(result.allCities.first).count == 2)
        let visit = try #require(result.visits(for: short).first)
        #expect(visit.start == first)
        #expect(visit.end == second)
        #expect(visit.count == 2)
        #expect(result.stops.count == 1)
        #expect(try #require(result.stops.first).assetIDs == ["one", "two"])
    }

    @Test func CNDisplayNormalizationDoesNotChangeEntityIdentityOrOtherCountryLabels() {
        let cn = CityID(countryCode: "CN", entityID: "wd:Q16572", administrativeArea: "广东省", locality: "广州市")!
        #expect(cn.locality == "广州")
        #expect(cn.administrativeArea == "广东")
        let municipality = CityID(countryCode: "CN", entityID: "wd:Q8686", administrativeArea: "上海市", locality: "上海市")!
        #expect(municipality.administrativeArea == "上海")
        #expect(municipality.locality == "上海")
        #expect(cn == CityID(countryCode: "CN", entityID: cn.entityID, administrativeArea: "其他省", locality: "广州市"))
        let other = CityID(countryCode: "US", entityID: cn.entityID, administrativeArea: "广东省", locality: "广州市")!
        #expect(other.administrativeArea == "广东省")
        #expect(other.locality == "广州市")
        #expect(cn != other)
    }

    private func date(_ day: Day) -> Date { clock.date(day)!.addingTimeInterval(3600) }
    private func asset(_ id: String, _ date: Date?, _ point: Coordinate?,
                       type: PHAssetMediaType = .image) -> AssetMetadata {
        AssetMetadata(id: id, mediaType: type, capturedAt: date,
                      coordinate: point.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
                      pixelWidth: 100, pixelHeight: 100, duration: 0)!
    }
    private func snapshot(_ assets: [AssetMetadata], _ state: BrowsingState = BrowsingState()) -> BrowseSnapshot {
        BrowseSnapshot(assets: assets, places: [p: a, q: b], state: state, clock: clock)
    }
}
