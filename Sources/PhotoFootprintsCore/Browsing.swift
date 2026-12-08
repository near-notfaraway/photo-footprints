import Foundation

public struct Day: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int
    public init(_ year: Int, _ month: Int, _ day: Int) {
        self.year = year; self.month = month; self.day = day
    }
    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

public struct YearMonth: Equatable, Sendable {
    public let year: Int
    public let month: Int
    public init(_ year: Int, _ month: Int) { self.year = year; self.month = month }
    public func shifted(by months: Int) -> Self {
        let index = year * 12 + month - 1 + months
        return Self(index / 12, index % 12 + 1)
    }
}

public struct BrowseClock: Sendable {
    public var calendar: Calendar
    public init(timeZone: TimeZone = .current) {
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
    }
    public func date(_ day: Day) -> Date? {
        guard let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)),
              self.day(date) == day else { return nil }
        return calendar.startOfDay(for: date)
    }
    public func day(_ date: Date) -> Day {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return Day(parts.year!, parts.month!, parts.day!)
    }
    public func interval(start: Day, end: Day) -> DateInterval? {
        guard start <= end, let first = date(start), let last = date(end),
              let next = calendar.date(byAdding: .day, value: 1, to: last) else { return nil }
        return DateInterval(start: first, end: next)
    }
}

public enum TimeSelection: Equatable, Sendable {
    case all, unknown, range(Day, Day)
}

public struct RouteStop: Equatable, Identifiable, Sendable {
    public var id: Int { number }
    public let number: Int
    public let cityID: CityID
    public var assetIDs: [String]
    public let start: Date
    public var end: Date
}

public struct BrowsingState: Equatable, Sendable {
    public private(set) var selectedCityID: CityID?
    public private(set) var timeSelection: TimeSelection = .all
    public private(set) var displayedMonth: YearMonth
    public private(set) var rangeDraftStart: Day?
    public private(set) var rangeError: String?
    public private(set) var routeVisible = false
    public private(set) var selectedStop: RouteStop?
    public private(set) var selectedAssetID: String?
    public init() {
        let day = BrowseClock().day(Date())
        displayedMonth = YearMonth(day.year, day.month)
    }
    public mutating func browse(_ month: YearMonth) { displayedMonth = month }
    public mutating func selectWholeMonth(clock: BrowseClock) {
        let first = Day(displayedMonth.year, displayedMonth.month, 1)
        guard let date = clock.date(first),
              let count = clock.calendar.range(of: .day, in: .month, for: date) else { return }
        selectTime(.range(first, Day(first.year, first.month, count.count)))
    }
    public mutating func selectTime(_ time: TimeSelection) {
        timeSelection = time
        if time == .unknown { selectedCityID = nil }
        rangeDraftStart = nil
        rangeError = nil
        selectedStop = nil
        routeVisible = false
    }
    public mutating func selectDay(_ day: Day) {
        if let start = rangeDraftStart {
            guard day >= start else {
                rangeError = "结束日不能早于起始日，请重新选择。"
                return
            }
            selectTime(.range(start, day))
        } else {
            selectTime(.range(day, day))
            rangeDraftStart = day
        }
    }
    public mutating func selectCity(_ city: CityID?) {
        selectedCityID = city
        selectedStop = nil
    }
    public mutating func clearTime() { selectTime(.all) }
    public mutating func clearCity() { selectCity(nil) }
    public mutating func clearAll() { clearTime(); clearCity() }
    public mutating func clearStop() { selectedStop = nil }
    public mutating func viewAsset(_ id: String) { selectedAssetID = id }
    public mutating func closeViewer() { selectedAssetID = nil }
    public func adjacentAssetID(by offset: Int, orderedIDs: [String]) -> String? {
        guard let id = selectedAssetID, let index = orderedIDs.firstIndex(of: id),
              orderedIDs.indices.contains(index + offset) else { return nil }
        return orderedIDs[index + offset]
    }
    public mutating func reconcileViewer(assetIDs: [String], libraryReady: Bool) {
        guard libraryReady, let id = selectedAssetID, !assetIDs.contains(id) else { return }
        closeViewer()
    }
    public mutating func toggleRoute() {
        guard case .range = timeSelection, rangeDraftStart == nil else { return }
        routeVisible.toggle()
        selectedStop = nil
    }
    public mutating func selectStop(_ stop: RouteStop) {
        guard routeVisible else { return }
        selectedStop = stop
    }
    public mutating func reconcile(with snapshot: BrowseSnapshot) {
        if let city = selectedCityID, !snapshot.allCities.contains(where: { $0.cityID == city }) {
            clearCity()
        }
        if let stop = selectedStop, !snapshot.stops.contains(stop) {
            clearStop()
        }
    }
}

public struct CitySummary: Identifiable, Sendable {
    public var id: CityID { cityID }
    public let cityID: CityID
    public let coordinate: Coordinate
    public let count: Int
}

public struct Visit: Identifiable, Sendable {
    public var id: Day { start }
    public let start: Day
    public var end: Day
    public var count: Int
}

public struct BrowseSnapshot: Sendable {
    public let visibleAssets: [AssetMetadata]
    public let mapCities: [CitySummary]
    public let allCities: [CitySummary]
    public let stops: [RouteStop]
    public let datedCounts: [Day: Int]
    public let years: [Int]
    private let assets: [AssetMetadata]
    private let places: [Coordinate: CityID]
    private let clock: BrowseClock

    public init(assets: [AssetMetadata], places: [Coordinate: CityID], state: BrowsingState, clock: BrowseClock) {
        let sorted = AssetMetadata.chronological(assets)
        self.assets = sorted
        self.places = places
        self.clock = clock
        func city(_ asset: AssetMetadata) -> CityID? { asset.coordinate.flatMap { places[$0] } }
        let interval: DateInterval?
        if case let .range(start, end) = state.timeSelection {
            interval = clock.interval(start: start, end: end)
        } else { interval = nil }
        let timed = sorted.filter { asset in
            switch state.timeSelection {
            case .all: return true
            case .unknown: return asset.capturedAt == nil
            case .range:
                guard let date = asset.capturedAt, let interval else { return false }
                return date >= interval.start && date < interval.end
            }
        }
        let selectedIDs = state.selectedStop.map { Set($0.assetIDs) }
        visibleAssets = timed.filter {
            if let selectedIDs { return selectedIDs.contains($0.id) }
            return state.selectedCityID == nil || city($0) == state.selectedCityID
        }
        // Representatives come from the full current library, never the time intersection.
        var representatives: [CityID: Coordinate] = [:]
        var counts: [CityID: Int] = [:]
        var timeCounts: [CityID: Int] = [:]
        var days: [Day: Int] = [:]
        var years = Set<Int>()
        for asset in sorted {
            if let id = city(asset), let coordinate = asset.coordinate {
                if representatives[id] == nil { representatives[id] = coordinate }
                counts[id, default: 0] += 1
            }
            if let date = asset.capturedAt {
                let day = clock.day(date)
                years.insert(day.year)
                if state.selectedCityID == nil || city(asset) == state.selectedCityID {
                    days[day, default: 0] += 1
                }
            }
        }
        for asset in timed {
            if let id = city(asset) { timeCounts[id, default: 0] += 1 }
        }
        func summaries(_ counts: [CityID: Int]) -> [CitySummary] {
            counts.compactMap { id, count in
                representatives[id].map { CitySummary(cityID: id, coordinate: $0, count: count) }
            }.sorted { $0.cityID.sortKey < $1.cityID.sortKey }
        }
        allCities = summaries(counts)
        mapCities = summaries(timeCounts)
        datedCounts = days
        self.years = years.sorted()
        var route: [RouteStop] = []
        if state.routeVisible, case .range = state.timeSelection, state.rangeDraftStart == nil {
            for asset in timed {
                guard let id = city(asset), asset.coordinate != nil, let date = asset.capturedAt else { continue }
                if route.last?.cityID == id {
                    route[route.count - 1].assetIDs.append(asset.id)
                    route[route.count - 1].end = date
                } else {
                    route.append(RouteStop(number: route.count + 1, cityID: id,
                                           assetIDs: [asset.id], start: date, end: date))
                }
            }
        }
        stops = route
    }

    public func visits(for city: CityID) -> [Visit] {
        var counts: [Day: Int] = [:]
        for asset in assets {
            guard let point = asset.coordinate, places[point] == city, let date = asset.capturedAt else { continue }
            counts[clock.day(date), default: 0] += 1
        }
        var visits: [Visit] = []
        for day in counts.keys.sorted() {
            if let last = visits.last, let date = clock.date(last.end),
               let next = clock.calendar.date(byAdding: .day, value: 1, to: date), clock.day(next) == day {
                visits[visits.count - 1].end = day
                visits[visits.count - 1].count += counts[day]!
            } else {
                visits.append(Visit(start: day, end: day, count: counts[day]!))
            }
        }
        return visits
    }

    public func unknownCount(for city: CityID?) -> Int {
        assets.filter {
            $0.capturedAt == nil && (city == nil || $0.coordinate.flatMap { places[$0] } == city)
        }.count
    }
}
