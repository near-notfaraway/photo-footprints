import AppKit
import MapKit
import PhotoFootprintsCore
import Photos
import SwiftUI
import Testing
@testable import PhotoFootprints

@Suite(.serialized) @MainActor
struct MapCalloutTests {
    private let clock = BrowseClock(timeZone: .gmt)
    private let a = CityID(countryCode: "CN", entityID: "wd:Q16572", administrativeArea: "广东", locality: "广州")!
    private let b = CityID(countryCode: "CN", entityID: "wd:Q59223", administrativeArea: "广东", locality: "东莞")!
    private let p = Coordinate(latitude: 23.1, longitude: 113.3)
    private let q = Coordinate(latitude: 23.0, longitude: 113.8)

    @Test func returnTripHasSeparateDirectedSegmentsAndDatelineFitsLocally() throws {
        let result = snapshot(routeState())
        let segments = CityMapView.routeLegs(cities: result.mapCities, stops: result.stops)
        #expect(segments.count == 2)
        #expect(segments.map(\.lane) == [1, -1])
        #expect(segments[0].start == segments[1].end)
        #expect(segments[0].end == segments[1].start)
        #expect(CityMapView.routeLegs(cities: result.mapCities, stops: Array(result.stops.prefix(1))).isEmpty)
        let west = MKMapPoint(CLLocationCoordinate2D(latitude: 15, longitude: -179))
        let east = MKMapPoint(CLLocationCoordinate2D(latitude: 14, longitude: 179))
        let rect = try #require(CityMapView.fitRect([west, east]))
        #expect(rect.width < MKMapRect.world.width / 100)
    }

    @Test func hiddenNativeMarkerSwitchPreservesConfigurationAndSelectionAcrossCameraUpdates() async throws {
        _ = NSApplication.shared
        let state = routeState()
        let result = snapshot(state)
        let host = NSHostingView(rootView: NativeMapHarness(result: result, state: state))
        let frame = NSRect(x: 0, y: 0, width: 480, height: 220)
        let window = NSWindow(contentRect: frame, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.frame = frame
        host.layoutSubtreeIfNeeded()
        // A never-shown window proves configuration, not rendered attachment or clipping.
        // Real mouse, attachment and clipping checks belong to main's visible-window protocol.
        #expect(!window.isVisible)
        try await Task.sleep(for: .milliseconds(500))
        let nativeMap = try #require(findMap(in: host))
        let coordinator = try #require(nativeMap.delegate as? CityMapView.Coordinator)
        for city in [b, a, b, a] {
            let point = try #require(coordinator.points.first { $0.city.cityID == city })
            // Programmatic MapKit selection is not a substitute for real mouse validation.
            nativeMap.selectAnnotation(point, animated: true)
            try await Task.sleep(for: .milliseconds(500))
            let marker = try #require(nativeMap.view(for: point) as? MKMarkerAnnotationView)
            let accessory = try #require(marker.detailCalloutAccessoryView)
            let originalButtons = buttons(in: accessory)
            #expect(marker.annotation === point)
            #expect(marker.isSelected)
            #expect(marker.canShowCallout)
            #expect(originalButtons.map(\.title) == result.stops
                .filter { $0.cityID == city }
                .map { "第 \($0.number) 站 · \($0.assetIDs.count) 条记录" })
            coordinator.configure(marker, point: point)
            #expect(marker.detailCalloutAccessoryView === accessory)
            let updatedButtons = buttons(in: accessory)
            #expect(updatedButtons.count == originalButtons.count)
            #expect(zip(updatedButtons, originalButtons).allSatisfy { pair in pair.0 === pair.1 })
            var region = nativeMap.region
            region.center.latitude += 0.01
            region.center.longitude += 0.01
            region.span.latitudeDelta *= 0.8
            region.span.longitudeDelta *= 0.8
            nativeMap.setRegion(region, animated: false)
            try await Task.sleep(for: .milliseconds(500))
            #expect(coordinator.points.contains { $0 === point })
            #expect(marker.isSelected)
            #expect(marker.canShowCallout)
            #expect(marker.detailCalloutAccessoryView === accessory)
            #expect(nativeMap.selectedAnnotations.contains { ($0 as? CityPoint) === point })
            #expect(nativeMap.selectedAnnotations.count == 1)
            if city == b {
                coordinator.parent.selectStop(result.stops[1])
                try await Task.sleep(for: .milliseconds(500))
                #expect(coordinator.parent.selectedCity == b)
                #expect(marker.isSelected)
                #expect(marker.detailCalloutAccessoryView === accessory)
            }
        }
    }

    @Test func calloutHasUsableSizeAndSurvivesSelectionUpdates() throws {
        _ = NSApplication.shared
        var state = routeState()
        let result = snapshot(state)
        let coordinator = map(result, state: state).makeCoordinator()
        let marker = MKMarkerAnnotationView(annotation: nil, reuseIdentifier: "test")
        let city = try #require(result.mapCities.first { $0.cityID == a })
        let point = CityPoint(city: city)
        coordinator.configure(marker, point: point)
        let accessory = try #require(marker.detailCalloutAccessoryView)
        #expect(accessory.frame.width > 100)
        #expect(accessory.frame.height >= 50)
        state.selectStop(try #require(result.stops.last))
        coordinator.parent = map(snapshot(state), state: state)
        coordinator.configure(marker, point: point)
        #expect(marker.detailCalloutAccessoryView === accessory)
        state.clearStop()
        coordinator.parent = map(snapshot(state), state: state)
        coordinator.configure(marker, point: point)
        #expect(marker.detailCalloutAccessoryView === accessory)
    }

    @Test func everyCalloutButtonSelectsItsOccurrenceAndClearRestoresCityIntersection() throws {
        _ = NSApplication.shared
        var state = routeState()
        let result = snapshot(state)
        #expect(result.visibleAssets.count == 28)
        #expect(result.stops.map { $0.assetIDs.count } == [12, 3, 16])
        let coordinator = map(result, state: state, selectStop: { state.selectStop($0) }).makeCoordinator()
        for city in result.mapCities {
            let marker = MKMarkerAnnotationView(annotation: nil, reuseIdentifier: "test")
            coordinator.configure(marker, point: CityPoint(city: city))
            let accessory = try #require(marker.detailCalloutAccessoryView)
            accessory.layoutSubtreeIfNeeded()
            for button in buttons(in: accessory) {
                #expect(button.frame.width > 0)
                #expect(button.frame.height > 0)
                let center = accessory.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
                let hit = accessory.hitTest(center)
                #expect(hit === button || hit?.isDescendant(of: button) == true)
                button.performClick(nil)
                let stop = try #require(state.selectedStop)
                #expect(snapshot(state).visibleAssets.count == stop.assetIDs.count)
                #expect(state.selectedCityID == a)
                state.clearStop()
                #expect(snapshot(state).visibleAssets.count == 28)
            }
        }
    }

    @Test func countUpdatesPreserveSelectedAnnotation() throws {
        _ = NSApplication.shared
        let state = routeState()
        let result = snapshot(state)
        let coordinator = map(result, state: state).makeCoordinator()
        let nativeMap = MKMapView(frame: NSRect(x: 0, y: 0, width: 480, height: 220))
        nativeMap.delegate = coordinator
        coordinator.updatePoints(in: nativeMap)
        let point = try #require(coordinator.points.first { $0.city.cityID == a })
        nativeMap.selectAnnotation(point, animated: false)
        coordinator.parent = map(snapshot(state, extra: true), state: state)
        coordinator.updatePoints(in: nativeMap)
        #expect(coordinator.points.first { $0.city.cityID == a } === point)
        #expect(nativeMap.selectedAnnotations.contains { ($0 as? CityPoint) === point })
        #expect(point.city.count == 29)
    }

    @Test func recognitionUpdateDoesNotDetachFocusedCalloutButton() throws {
        _ = NSApplication.shared
        let state = routeState()
        let result = snapshot(state)
        let coordinator = map(result, state: state).makeCoordinator()
        let marker = MKMarkerAnnotationView(annotation: nil, reuseIdentifier: "test")
        let point = CityPoint(city: try #require(result.mapCities.first { $0.cityID == a }))
        coordinator.configure(marker, point: point)
        let accessory = try #require(marker.detailCalloutAccessoryView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.addSubview(accessory)
        accessory.layoutSubtreeIfNeeded()
        let button = try #require(buttons(in: accessory).last)
        #expect(window.makeFirstResponder(button))
        coordinator.parent = map(snapshot(state, extra: true), state: state)
        coordinator.configure(marker, point: point)
        #expect(marker.detailCalloutAccessoryView === accessory)
        #expect(window.firstResponder === button)
        #expect(buttons(in: accessory).last === button)
    }

    @Test func browserFitsCompactWorkAreaWithSixWeekCalendar() throws {
        _ = NSApplication.shared
        var state = routeState()
        state.browse(YearMonth(2026, 8))
        let resolver = CityResolver(cache: CityCache(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("unused-view-test-cache.json")))
        let result = snapshot(state)
        let host = NSHostingView(rootView: BrowserView(
            result: result, assetCount: 31, resolver: resolver, clock: clock,
            state: .constant(state), mapRegion: .constant(nil), descending: .constant(false),
            mediaRequests: NoMediaRequests(), revision: 0).frame(width: 760))
        let size = host.fittingSize
        print("Synthetic browser minimum size: \(size)")
        #expect(size.height <= 540)
        #expect(size.width <= 760)
    }

    private func routeState() -> BrowsingState {
        var state = BrowsingState()
        state.browse(YearMonth(2016, 9))
        state.selectWholeMonth(clock: clock)
        state.selectCity(a)
        state.toggleRoute()
        return state
    }
    private func snapshot(_ state: BrowsingState, extra: Bool = false) -> BrowseSnapshot {
        let first = clock.date(Day(2016, 9, 10))!
        let records = (0..<(extra ? 32 : 31)).map { index in
            AssetMetadata(id: String(format: "synthetic-%02d", index), mediaType: .image,
                          capturedAt: first.addingTimeInterval(Double(index)),
                          coordinate: CLLocationCoordinate2D(
                            latitude: (12..<15).contains(index) ? q.latitude : p.latitude,
                            longitude: (12..<15).contains(index) ? q.longitude : p.longitude),
                          pixelWidth: 100, pixelHeight: 100, duration: 0)!
        }
        return BrowseSnapshot(assets: records, places: [p: a, q: b], state: state, clock: clock)
    }
    private func map(_ result: BrowseSnapshot, state: BrowsingState,
                     selectStop: @escaping (RouteStop) -> Void = { _ in }) -> CityMapView {
        CityMapView(cities: result.mapCities, stops: result.stops, selectedCity: state.selectedCityID,
                    fitToken: 0, region: .constant(nil), selectCity: { _ in }, selectStop: selectStop)
    }
    private func buttons(in view: NSView) -> [NSButton] {
        if let button = view as? NSButton { return [button] }
        return view.subviews.flatMap { buttons(in: $0) }
    }
    private func findMap(in view: NSView) -> MKMapView? {
        if let map = view as? MKMapView { return map }
        return view.subviews.compactMap { findMap(in: $0) }.first
    }
}

@MainActor private final class NoMediaRequests: MediaRequesting {
    func request(_ target: MediaTarget, receive: @escaping @MainActor @Sendable (MediaEvent) -> Void) -> PHImageRequestID {
        PHInvalidImageRequestID
    }
    func cancel(_ id: PHImageRequestID) {}
}

private struct NativeMapHarness: View {
    let result: BrowseSnapshot
    @State var state: BrowsingState
    @State private var region: MKCoordinateRegion?

    var body: some View {
        CityMapView(cities: result.mapCities, stops: result.stops,
                    selectedCity: state.selectedStop?.cityID ?? state.selectedCityID,
                    fitToken: 0, region: $region, selectCity: { state.selectCity($0) },
                    selectStop: { state.selectStop($0) })
    }
}
