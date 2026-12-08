import CoreLocation
import Photos
import Testing
@testable import PhotoFootprintsCore

struct PhotoKitContractTests {
    @Test func fetchOptionsIncludeImagesAndVideosButNotHiddenOrAudio() {
        let options = PhotoKitLibrary.metadataFetchOptions()
        #expect(!options.includeHiddenAssets)
        #expect(options.includeAllBurstAssets)
        #expect(options.fetchLimit == 0)
        for type in [PHAssetMediaType.image, .video] {
            #expect(options.predicate?.evaluate(with: ["mediaType": type.rawValue]) == true)
        }
        #expect(options.predicate?.evaluate(with: ["mediaType": PHAssetMediaType.audio.rawValue]) == false)
        #expect(options.predicate?.evaluate(with: ["mediaType": PHAssetMediaType.unknown.rawValue]) == false)
    }

    @Test func mapsPhotoKitAssetPropertiesIntoTheSameMetadataUsedByTheList() {
        let source = SyntheticAsset()
        let record = AssetMetadata(asset: source)
        #expect(record?.id == source.localIdentifier)
        #expect(record?.kind == .livePhoto)
        #expect(record?.capturedAt == source.creationDate)
        #expect(record?.coordinate?.latitude == 30.25)
        #expect(record?.coordinate?.longitude == 120.15)
        #expect(record?.pixelWidth == 1920)
        #expect(record?.pixelHeight == 1080)
        #expect(record?.duration == 3.5)
    }
}

// Overrides expose synthetic properties only; no fetch or native photo writes.
private final class SyntheticAsset: PHAsset, @unchecked Sendable {
    override var localIdentifier: String { "synthetic-native-asset" }
    override var mediaType: PHAssetMediaType { .image }
    override var mediaSubtypes: PHAssetMediaSubtype { .photoLive }
    override var creationDate: Date? { Date(timeIntervalSince1970: 100) }
    override var location: CLLocation? { CLLocation(latitude: 30.25, longitude: 120.15) }
    override var pixelWidth: Int { 1920 }
    override var pixelHeight: Int { 1080 }
    override var duration: TimeInterval { 3.5 }
}
