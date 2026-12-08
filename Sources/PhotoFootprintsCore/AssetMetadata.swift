import CoreLocation
import Foundation
import Photos

public enum MediaKind: String, Sendable {
    case photo, livePhoto, video
}

public struct Coordinate: Hashable, Codable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct AssetMetadata: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: MediaKind
    public let capturedAt: Date?
    public let coordinate: Coordinate?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let duration: TimeInterval

    public init?(
        id: String, mediaType: PHAssetMediaType, subtypes: PHAssetMediaSubtype = [],
        capturedAt: Date?, coordinate: CLLocationCoordinate2D?,
        pixelWidth: Int, pixelHeight: Int, duration: TimeInterval
    ) {
        switch mediaType {
        case .image: kind = subtypes.contains(.photoLive) ? .livePhoto : .photo
        case .video: kind = .video
        default: return nil
        }
        self.id = id
        self.capturedAt = capturedAt
        if let coordinate, CLLocationCoordinate2DIsValid(coordinate) {
            self.coordinate = Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
        } else {
            self.coordinate = nil
        }
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
    }

    public static func chronological(_ assets: [Self]) -> [Self] {
        assets.sorted {
            switch ($0.capturedAt, $1.capturedAt) {
            case let (left?, right?) where left != right: return left < right
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.id < $1.id
            }
        }
    }

    public init?(asset: PHAsset) {
        self.init(id: asset.localIdentifier, mediaType: asset.mediaType,
                  subtypes: asset.mediaSubtypes, capturedAt: asset.creationDate,
                  coordinate: asset.location?.coordinate,
                  pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, duration: asset.duration)
    }
}
