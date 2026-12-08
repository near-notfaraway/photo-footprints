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
        let map = MKMapView()
        map.delegate = context.coordinator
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
        let citySetChanged = coordinator.points.map { $0.city.cityID } != cities.map(\.cityID)
        coordinator.updatePoints(in: map)
        let points = coordinator.points
        for point in coordinator.points {
            guard let view = map.view(for: point) as? MKMarkerAnnotationView else { continue }
            coordinator.configure(view, point: point)
        }
        let routeCoordinates = stops.compactMap { stop in cities.first { $0.cityID == stop.cityID }?.coordinate }
        if coordinator.routeCoordinates != routeCoordinates {
            map.removeOverlays(map.overlays)
            coordinator.routeCoordinates = routeCoordinates
            if routeCoordinates.count > 1 {
                var coordinates = routeCoordinates.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                map.addOverlay(MKPolyline(coordinates: &coordinates, count: coordinates.count))
            }
        }
        if !cities.isEmpty && (region == nil || citySetChanged || coordinator.fitToken != fitToken) {
            let rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: .init(width: 1, height: 1))) }
            if cities.count == 1 {
                map.setRegion(MKCoordinateRegion(center: points[0].coordinate,
                                                span: .init(latitudeDelta: 0.6, longitudeDelta: 0.6)), animated: false)
            } else {
                map.setVisibleMapRect(rect, edgePadding: .init(top: 55, left: 55, bottom: 55, right: 55), animated: false)
            }
            coordinator.fitToken = fitToken
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: CityMapView
        var points: [CityPoint] = []
        var routeCoordinates: [Coordinate] = []
        var fitToken = -1
        init(_ parent: CityMapView) { self.parent = parent }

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
            let color = NSColor(red: 0.14, green: 0.42, blue: 0.32, alpha: 1)
            view.markerTintColor = selected ? color : color.withAlphaComponent(0.65)
            let stops = parent.stops.filter { $0.cityID == point.city.cityID }
            let numbers = stops.map { String($0.number) }
            view.glyphText = numbers.isEmpty ? String(point.city.count) : numbers.joined(separator: ",")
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
            let renderer = MKPolylineRenderer(overlay: overlay)
            renderer.strokeColor = NSColor(red: 0.14, green: 0.42, blue: 0.32, alpha: 0.85)
            renderer.lineWidth = 3
            renderer.lineDashPattern = [7, 4]
            return renderer
        }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let region = mapView.region
            DispatchQueue.main.async { [weak self] in self?.parent.region = region }
        }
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
