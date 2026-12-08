import CoreLocation
import Foundation
import Photos
import Testing
@testable import PhotoFootprintsCore

struct AssetMetadataTests {
    @Test func mediaClassificationUsesNativeTypesAndLiveSubtype() {
        #expect(asset(type: .image)?.kind == .photo)
        #expect(asset(type: .image, subtypes: [.photoLive, .photoHDR])?.kind == .livePhoto)
        #expect(asset(type: .video, subtypes: .videoHighFrameRate)?.kind == .video)
        #expect(asset(type: .audio) == nil)
        #expect(asset(type: .unknown) == nil)
    }

    @Test func preservesMetadataWithoutInventingMissingDateOrLocation() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let known = asset(date: date, coordinate: .init(latitude: 30.25, longitude: 120.15))!
        #expect(known.capturedAt == date)
        #expect(known.coordinate?.latitude == 30.25)
        #expect(known.coordinate?.longitude == 120.15)
        #expect(known.pixelWidth == 4032)
        #expect(known.pixelHeight == 3024)
        #expect(known.duration == 12.5)
        #expect(known.id == "synthetic")
        #expect(asset(date: nil)?.capturedAt == nil)
        #expect(asset(coordinate: nil)?.coordinate == nil)
        #expect(asset(date: nil, coordinate: .init(latitude: 0, longitude: 0))?.coordinate != nil)
    }

    @Test func rejectsInvalidCoordinatesButKeepsTheAsset() {
        for point in [
            CLLocationCoordinate2D(latitude: 91, longitude: 0),
            .init(latitude: 0, longitude: -181),
            .init(latitude: .nan, longitude: 0),
            .init(latitude: 0, longitude: .infinity)
        ] {
            let record = asset(coordinate: point)
            #expect(record != nil)
            #expect(record?.coordinate == nil)
        }
        #expect(asset(coordinate: .init(latitude: -90, longitude: 180))?.coordinate != nil)
        #expect(asset(coordinate: .init(latitude: 90, longitude: -180))?.coordinate != nil)
    }

    @Test func sortsOldestFirstWithStableIDTiesAndUnknownDatesLast() {
        let early = Date(timeIntervalSince1970: 100)
        let late = Date(timeIntervalSince1970: 200)
        let input = [
            asset(id: "unknown-b", date: nil)!,
            asset(id: "late", date: late)!,
            asset(id: "b", date: early)!,
            asset(id: "unknown-a", date: nil)!,
            asset(id: "a", date: early)!
        ]
        #expect(AssetMetadata.chronological(input).map(\.id) ==
                ["a", "b", "late", "unknown-a", "unknown-b"])
    }

    private func asset(
        id: String = "synthetic", type: PHAssetMediaType = .image,
        subtypes: PHAssetMediaSubtype = [], date: Date? = nil,
        coordinate: CLLocationCoordinate2D? = nil
    ) -> AssetMetadata? {
        AssetMetadata(id: id, mediaType: type, subtypes: subtypes, capturedAt: date,
                      coordinate: coordinate, pixelWidth: 4032, pixelHeight: 3024, duration: 12.5)
    }
}
