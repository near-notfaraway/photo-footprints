import Foundation

public struct Day: Hashable, Comparable, Codable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int
    public init(_ year: Int, _ month: Int, _ day: Int) {
        self.year = year; self.month = month; self.day = day
    }
    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
    public var isValid: Bool {
        (1...9999).contains(year) && (1...12).contains(month) && (1...31).contains(day)
            && BrowseClock(timeZone: TimeZone(secondsFromGMT: 0)!).date(self) != nil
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
    public private(set) var unknownLocation = false
    public private(set) var timeSelection: TimeSelection = .all
    public private(set) var displayedMonth: YearMonth
    public private(set) var rangeDraftStart: Day?
    public private(set) var rangeError: String?
    public private(set) var routeVisible = false
    public private(set) var selectedStop: RouteStop?
    public private(set) var selectedAssetID: String?
    private var viewerOriginID: String?
    private var viewerOpeningOrder: [String] = []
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
        if time == .unknown { clearCity() }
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
        unknownLocation = false
        selectedStop = nil
    }
    public mutating func selectUnknownLocation() {
        clearCity()
        if timeSelection == .unknown { clearTime() }
        unknownLocation = true
        routeVisible = false
    }
    public mutating func clearTime() { selectTime(.all) }
    public mutating func clearCity() { selectCity(nil) }
    public mutating func clearAll() { clearTime(); clearCity() }
    public mutating func clearStop() { selectedStop = nil }
    public mutating func viewAsset(_ id: String, orderedIDs: [String] = []) {
        if selectedAssetID == nil {
            viewerOriginID = id
            viewerOpeningOrder = orderedIDs
        }
        selectedAssetID = id
    }
    public mutating func closeViewer() { selectedAssetID = nil }
    public func adjacentAssetID(by offset: Int, orderedIDs: [String]) -> String? {
        guard let id = selectedAssetID else { return nil }
        if let index = orderedIDs.firstIndex(of: id) {
            guard let target = orderedIDs.index(index, offsetBy: offset,
                                               limitedBy: offset < 0 ? orderedIDs.startIndex : orderedIDs.endIndex),
                  target != orderedIDs.endIndex else { return nil }
            return orderedIDs[target]
        }
        guard offset == -1 || offset == 1 else { return nil }
        return openingNeighbor(of: id, direction: offset, visible: Set(orderedIDs))
    }
    public mutating func takeViewerReturnID(orderedIDs: [String]) -> String? {
        guard selectedAssetID == nil, let origin = viewerOriginID else { return nil }
        defer {
            viewerOriginID = nil
            viewerOpeningOrder = []
        }
        if orderedIDs.contains(origin) { return origin }
        let visible = Set(orderedIDs)
        guard let index = viewerOpeningOrder.firstIndex(of: origin) else { return orderedIDs.first }
        for distance in 1..<viewerOpeningOrder.count {
            for i in [index + distance, index - distance]
            where viewerOpeningOrder.indices.contains(i) && visible.contains(viewerOpeningOrder[i]) {
                return viewerOpeningOrder[i]
            }
        }
        return orderedIDs.first
    }
    private func openingNeighbor(of id: String, direction: Int, visible: Set<String>) -> String? {
        guard let index = viewerOpeningOrder.firstIndex(of: id) else { return nil }
        var i = index + direction
        while viewerOpeningOrder.indices.contains(i) {
            if visible.contains(viewerOpeningOrder[i]) { return viewerOpeningOrder[i] }
            i += direction
        }
        return nil
    }
    public mutating func reconcileViewer(assetIDs: [String], libraryReady: Bool) {
        guard libraryReady, let id = selectedAssetID, !assetIDs.contains(id) else { return }
        closeViewer()
    }
    public mutating func toggleRoute() {
        guard case .range = timeSelection, rangeDraftStart == nil, !unknownLocation else { return }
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

public struct BrowseDetails: Sendable {
    public let day: Day?
    public let city: CityID?
    public let manualDay: Bool
    public let manualCity: Bool
}

public struct BrowseSnapshot: Sendable {
    public let visibleAssets: [AssetMetadata]
    public let mapCities: [CitySummary]
    public let allCities: [CitySummary]
    public let stops: [RouteStop]
    public let datedCounts: [Day: Int]
    public let years: [Int]
    public let unknownLocationCount: Int
    public let details: [String: BrowseDetails]

    public init(assets: [AssetMetadata], places: [Coordinate: CityID], state: BrowsingState, clock: BrowseClock,
                tags: [String: ManualTag] = [:], directory: [ManualCityID: CityChoice] = [:]) {
        let chronological = AssetMetadata.chronological(assets)
        var representatives: [CityID: Coordinate] = [:]
        var resolved: [String: BrowseDetails] = [:]
        for asset in chronological {
            let tag = tags[asset.id]
            let point = asset.coordinate
            let originalCity = point.flatMap { places[$0] }
            if let originalCity, let point, representatives[originalCity] == nil {
                representatives[originalCity] = point
            }
            let manual = tag?.city.flatMap { directory[$0] }
            resolved[asset.id] = BrowseDetails(day: asset.capturedAt.map(clock.day) ?? tag?.day,
                                               city: originalCity ?? manual?.city,
                                               manualDay: asset.capturedAt == nil && tag?.day != nil,
                                               manualCity: originalCity == nil && manual != nil)
        }
        details = resolved
        func city(_ asset: AssetMetadata) -> CityID? { resolved[asset.id]?.city }
        let sorted = chronological.sorted { left, right in
            let lhs = resolved[left.id]?.day
            let rhs = resolved[right.id]?.day
            if lhs == rhs { return false } // Stable sort keeps timestamps and IDs in order.
            guard let lhs else { return false }
            guard let rhs else { return true }
            return lhs < rhs
        }
        let timed = sorted.filter { asset in
            switch state.timeSelection {
            case .all: return true
            case .unknown: return resolved[asset.id]?.day == nil
            case let .range(start, end):
                guard let day = resolved[asset.id]?.day else { return false }
                return start <= day && day <= end
            }
        }
        let selectedIDs = state.selectedStop.map { Set($0.assetIDs) }
        unknownLocationCount = timed.filter { city($0) == nil }.count
        visibleAssets = timed.filter {
            if let selectedIDs { return selectedIDs.contains($0.id) }
            if state.unknownLocation { return city($0) == nil }
            return state.selectedCityID == nil || city($0) == state.selectedCityID
        }
        var counts: [CityID: Int] = [:]
        var timeCounts: [CityID: Int] = [:]
        var days: [Day: Int] = [:]
        var years = Set<Int>()
        for asset in sorted {
            if let id = city(asset) {
                counts[id, default: 0] += 1
            }
            if let day = resolved[asset.id]?.day {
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
                (representatives[id] ?? directory[ManualCityID(id)]?.coordinate)
                    .map { CitySummary(cityID: id, coordinate: $0, count: count) }
            }.sorted { $0.cityID.sortKey < $1.cityID.sortKey }
        }
        allCities = summaries(counts)
        mapCities = summaries(timeCounts)
        datedCounts = days
        self.years = years.sorted()
        var route: [RouteStop] = []
        if state.routeVisible, case .range = state.timeSelection, state.rangeDraftStart == nil {
            let timedIDs = Set(timed.map(\.id))
            for asset in chronological where timedIDs.contains(asset.id) {
                guard let id = city(asset), let date = asset.capturedAt else { continue }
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
        for detail in details.values {
            guard detail.city == city, let day = detail.day else { continue }
            counts[day, default: 0] += 1
        }
        var visits: [Visit] = []
        let civil = BrowseClock(timeZone: TimeZone(secondsFromGMT: 0)!)
        for day in counts.keys.sorted() {
            if let last = visits.last, let date = civil.date(last.end),
               let next = civil.calendar.date(byAdding: .day, value: 1, to: date), civil.day(next) == day {
                visits[visits.count - 1].end = day
                visits[visits.count - 1].count += counts[day]!
            } else {
                visits.append(Visit(start: day, end: day, count: counts[day]!))
            }
        }
        return visits
    }

    public func unknownCount(for city: CityID?) -> Int {
        details.values.filter {
            $0.day == nil && (city == nil || $0.city == city)
        }.count
    }
}
