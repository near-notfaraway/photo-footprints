import AppKit
import MapKit
import PhotoFootprintsCore
import SwiftUI

struct CityMapView: NSViewRepresentable {
    let cities: [CitySummary]
    let stops: [RouteStop]
    let selectedCity: CityID?
    let fitToken: Int
    @Binding var region: MKCoordinateRegion?
    let selectCity: (CityID) -> Void
    let selectStop: (RouteStop) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> MKMapView {
        let map = LayoutMap()
        map.delegate = context.coordinator
        map.onLayout = { [weak coordinator = context.coordinator] map in coordinator?.fitIfNeeded(in: map) }
        map.showsUserLocation = false
        map.showsCompass = true
        map.showsZoomControls = true
        map.pointOfInterestFilter = .excludingAll
        map.setAccessibilityLabel("原生拍摄城市地图")
        if let region { map.setRegion(region, animated: false) }
        return map
    }
    func updateNSView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.updatePoints(in: map)
        for point in coordinator.points {
            guard let view = map.view(for: point) as? MKMarkerAnnotationView else { continue }
            coordinator.configure(view, point: point)
        }
        let legs = Self.routeLegs(cities: cities, stops: stops)
        if coordinator.route?.legs != legs, coordinator.route != nil || !legs.isEmpty {
            if let route = coordinator.route { map.removeOverlay(route) }
            coordinator.route = legs.isEmpty ? nil : RouteOverlay(legs)
            if let route = coordinator.route { map.addOverlay(route, level: .aboveRoads) }
        }
        coordinator.fitIfNeeded(in: map)
    }

    static func fitRect(_ points: [MKMapPoint]) -> MKMapRect? {
        guard let first = points.first else { return nil }
        let world = MKMapRect.world.width
        let xs = points.map(\.x).sorted()
        var start = xs[0], width = xs[xs.count - 1] - xs[0]
        for (left, right) in zip(xs, xs.dropFirst()) where world - (right - left) < width {
            start = right
            width = world - (right - left)
        }
        var top = first.y, bottom = first.y
        for point in points { top = min(top, point.y); bottom = max(bottom, point.y) }
        return MKMapRect(x: start, y: top, width: width, height: bottom - top)
    }

    struct RouteLeg: Equatable {
        let start: Coordinate
        let end: Coordinate
        let lane: Int
    }

    static func routeLegs(cities: [CitySummary], stops: [RouteStop]) -> [RouteLeg] {
        struct Direction: Hashable {
            let from: CityID
            let to: CityID
            var reverse: Self { Self(from: to, to: from) }
        }
        let points = Dictionary(uniqueKeysWithValues: cities.map { ($0.cityID, $0.coordinate) })
        var seen = Set<Direction>()
        let directions = zip(stops, stops.dropFirst()).compactMap { from, to -> Direction? in
            let direction = Direction(from: from.cityID, to: to.cityID)
            return direction.from != direction.to && seen.insert(direction).inserted ? direction : nil
        }
        var added = Set<Direction>()
        return directions.compactMap { direction in
            guard let start = points[direction.from], let end = points[direction.to], start != end else { return nil }
            let lane = seen.contains(direction.reverse) ? (added.contains(direction.reverse) ? -1 : 1) : 0
            added.insert(direction)
            return RouteLeg(start: start, end: end, lane: lane)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: CityMapView
        var points: [CityPoint] = []
        fileprivate var route: RouteOverlay?
        private var fittedToken: Int?
        init(_ parent: CityMapView) {
            self.parent = parent
            fittedToken = parent.region == nil ? nil : parent.fitToken
        }

        func fitIfNeeded(in map: MKMapView) {
            guard fittedToken != parent.fitToken, map.bounds.width >= 160, map.bounds.height >= 100,
                  let first = points.first,
                  let rect = CityMapView.fitRect(points.map { MKMapPoint($0.coordinate) }) else { return }
            fittedToken = parent.fitToken
            if rect.width == 0 && rect.height == 0 {
                map.setRegion(MKCoordinateRegion(center: first.coordinate,
                                                span: .init(latitudeDelta: 0.6, longitudeDelta: 0.6)), animated: false)
            } else {
                let side = min(82, map.bounds.width / 5), vertical = min(56, map.bounds.height / 4)
                let minExtent = 8.0
                let bounds = rect.insetBy(dx: -max(0, (minExtent - rect.width) / 2),
                                          dy: -max(0, (minExtent - rect.height) / 2))
                map.setVisibleMapRect(bounds, edgePadding: .init(top: vertical, left: side, bottom: vertical, right: side),
                                      animated: false)
            }
        }

        func updatePoints(in map: MKMapView) {
            let updated = parent.cities.map { city in
                if let point = points.first(where: {
                    $0.city.cityID == city.cityID && $0.city.coordinate == city.coordinate
                }) {
                    point.city = city
                    return point
                }
                return CityPoint(city: city)
            }
            // Count and recognition updates must not remove an open callout's annotation.
            map.removeAnnotations(points.filter { old in !updated.contains { $0 === old } })
            map.addAnnotations(updated.filter { new in !points.contains { $0 === new } })
            points = updated
        }

        func configure(_ view: MKMarkerAnnotationView, point: CityPoint) {
            let selected = point.city.cityID == parent.selectedCity
            view.markerTintColor = selected ? .controlAccentColor : .secondaryLabelColor
            let stops = parent.stops.filter { $0.cityID == point.city.cityID }
            let numbers = stops.map { String($0.number) }
            view.glyphImage = selected ? NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil) : nil
            view.glyphText = selected ? nil : (numbers.isEmpty ? nil : (numbers.count == 1 ? numbers[0] : "·"))
            view.titleVisibility = .adaptive
            view.subtitleVisibility = .hidden
            view.displayPriority = .required
            view.canShowCallout = !stops.isEmpty
            if stops.isEmpty {
                view.detailCalloutAccessoryView = nil
            } else {
                let callout: RouteCalloutView
                if let existing = view.detailCalloutAccessoryView as? RouteCalloutView {
                    callout = existing
                } else {
                    callout = RouteCalloutView()
                }
                callout.update(stops: stops, target: self, action: #selector(selectRouteStop(_:)))
                if view.detailCalloutAccessoryView !== callout { view.detailCalloutAccessoryView = callout }
            }
            view.setAccessibilityLabel("地图城市 \(point.city.cityID.locality)，\(point.city.cityID.regionLabel)，\(point.city.count) 条记录")
            view.setAccessibilityValue(selected ? "当前城市" : "未选择城市")
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let point = annotation as? CityPoint else { return nil }
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "city") as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: point, reuseIdentifier: "city")
            view.annotation = point
            configure(view, point: point)
            return view
        }
        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let point = view.annotation as? CityPoint else { return }
            // Route markers expose each occurrence without replacing the retained city filter.
            guard !parent.stops.contains(where: { $0.cityID == point.city.cityID }) else { return }
            parent.selectCity(point.city.cityID)
            mapView.deselectAnnotation(point, animated: false)
        }
        @objc private func selectRouteStop(_ sender: RouteStopButton) {
            guard let stop = sender.stop, parent.stops.contains(stop) else { return }
            parent.selectStop(stop)
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let route = overlay as? RouteOverlay else { return MKOverlayRenderer(overlay: overlay) }
            return RouteRenderer(route: route, color: .controlAccentColor)
        }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let region = mapView.region
            DispatchQueue.main.async { [weak self] in self?.parent.region = region }
        }
    }
}

private final class LayoutMap: MKMapView {
    var onLayout: ((MKMapView) -> Void)?
    override func layout() {
        super.layout()
        onLayout?(self)
    }
}

private final class RouteOverlay: NSObject, MKOverlay {
    let legs: [CityMapView.RouteLeg]
    let boundingMapRect = MKMapRect.world
    var coordinate: CLLocationCoordinate2D { MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }

    init(_ legs: [CityMapView.RouteLeg]) { self.legs = legs }
}

private final class RouteRenderer: MKOverlayRenderer {
    private let legs: [CityMapView.RouteLeg]
    private let lineColor: CGColor

    init(route: RouteOverlay, color: NSColor) {
        legs = route.legs
        lineColor = color.cgColor
        super.init(overlay: route)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let world = MKMapRect.world.width
        let unit = 1 / zoomScale
        context.setStrokeColor(lineColor)
        context.setLineWidth(2.75 * unit)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        for leg in legs {
            let start = MKMapPoint(.init(latitude: leg.start.latitude, longitude: leg.start.longitude))
            let rawEnd = MKMapPoint(.init(latitude: leg.end.latitude, longitude: leg.end.longitude))
            let dx = rawEnd.x - start.x
            let wraps = abs(dx) > world / 2
            let endX = wraps ? rawEnd.x + (dx > 0 ? -world : world) : rawEnd.x
            for offset in wraps ? [0, dx > 0 ? world : -world] : [0] {
                let left = min(start.x, endX) + offset, top = min(start.y, rawEnd.y)
                let bounds = MKMapRect(x: left, y: top, width: abs(endX - start.x), height: abs(rawEnd.y - start.y))
                guard bounds.insetBy(dx: -20 * unit, dy: -20 * unit).intersects(mapRect) else { continue }
                let a = point(for: MKMapPoint(x: start.x + offset, y: start.y))
                let b = point(for: MKMapPoint(x: endX + offset, y: rawEnd.y))
                drawLeg(a, b, separated: leg.lane != 0, unit: unit, in: context)
            }
        }
    }

    private func drawLeg(_ start: CGPoint, _ end: CGPoint, separated: Bool, unit: CGFloat, in context: CGContext) {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let ux = dx / length, uy = dy / length
        let lane = separated ? 5 * unit : 0
        func at(_ along: CGFloat, _ across: CGFloat = 0) -> CGPoint {
            CGPoint(x: start.x + ux * along - uy * (lane + across),
                    y: start.y + uy * along + ux * (lane + across))
        }
        context.move(to: at(0))
        context.addLine(to: at(length))
        let mid = separated ? length * 0.56 : length / 2
        let head = min(9 * unit, max(3 * unit, length / 3))
        context.move(to: at(mid - head, head * 0.48))
        context.addLine(to: at(mid))
        context.addLine(to: at(mid - head, -head * 0.48))
        context.strokePath()
    }
}

private final class RouteStopButton: NSButton {
    var stop: RouteStop?
}

private final class RouteCalloutView: NSStackView {
    private var stops: [RouteStop] = []
    private var widthConstraint: NSLayoutConstraint?
    private var heightConstraint: NSLayoutConstraint?

    override var intrinsicContentSize: NSSize {
        let sizes = arrangedSubviews.map(\.fittingSize)
        return NSSize(width: sizes.map(\.width).max() ?? 0,
                      height: sizes.reduce(0) { $0 + $1.height } + CGFloat(max(0, sizes.count - 1)) * spacing)
    }

    func update(stops: [RouteStop], target: AnyObject, action: Selector) {
        guard self.stops != stops else { return }
        self.stops = stops
        orientation = .vertical
        alignment = .leading
        spacing = 6
        let existing = arrangedSubviews.compactMap { $0 as? RouteStopButton }
        let buttons = stops.map { stop in
            let button = existing.first { $0.stop?.number == stop.number }
                ?? RouteStopButton(title: "", target: target, action: action)
            button.title = "第 \(stop.number) 站 · \(stop.assetIDs.count) 条记录"
            button.stop = stop
            button.target = target
            button.action = action
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .vertical)
            button.setAccessibilityLabel("地图足迹第 \(stop.number) 站 \(stop.cityID.locality)，\(stop.cityID.regionLabel)，\(stop.assetIDs.count) 条记录")
            return button
        }
        for old in existing where !buttons.contains(where: { $0 === old }) {
            removeArrangedSubview(old)
            old.removeFromSuperview()
        }
        for (index, button) in buttons.enumerated() {
            if arrangedSubviews.firstIndex(where: { $0 === button }) != index {
                insertArrangedSubview(button, at: index)
            }
        }
        invalidateIntrinsicContentSize()
        let size = intrinsicContentSize
        setFrameSize(size)
        // MapKit needs both a measured frame and constraints for an interactive detail callout.
        if widthConstraint == nil {
            translatesAutoresizingMaskIntoConstraints = false
            widthConstraint = widthAnchor.constraint(equalToConstant: size.width)
            heightConstraint = heightAnchor.constraint(equalToConstant: size.height)
            NSLayoutConstraint.activate([widthConstraint!, heightConstraint!])
        }
        widthConstraint?.constant = size.width
        heightConstraint?.constant = size.height
    }
}

final class CityPoint: NSObject, MKAnnotation {
    var city: CitySummary
    var coordinate: CLLocationCoordinate2D { .init(latitude: city.coordinate.latitude, longitude: city.coordinate.longitude) }
    var title: String? { city.cityID.locality }
    var subtitle: String? { city.cityID.regionLabel }
    init(city: CitySummary) { self.city = city }
}
