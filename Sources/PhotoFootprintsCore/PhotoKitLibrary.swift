import Photos

@MainActor
public final class PhotoKitLibrary: NSObject, PhotoLibraryAccess,
    PHPhotoLibraryChangeObserver, PHPhotoLibraryAvailabilityObserver {
    private let reader = MetadataReader()
    private var handler: (@MainActor @Sendable (LibraryEvent) -> Void)?

    public override init() { super.init() }

    public var authorizationStatus: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    public var unavailabilityReason: String? {
        PHPhotoLibrary.shared().unavailabilityReason?.localizedDescription
    }

    public func requestAuthorization() async -> PHAuthorizationStatus {
        // PhotoKit's readWrite level is required for reading; this app never writes.
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    public func fetchMetadata() async throws -> [AssetMetadata] {
        try await reader.fetch()
    }

    public func startObserving(_ handler: @escaping @MainActor @Sendable (LibraryEvent) -> Void) {
        if self.handler == nil {
            PHPhotoLibrary.shared().register(self as any PHPhotoLibraryChangeObserver)
            PHPhotoLibrary.shared().register(self as any PHPhotoLibraryAvailabilityObserver)
        }
        self.handler = handler
    }

    public func stopObserving() {
        guard handler != nil else { return }
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        PHPhotoLibrary.shared().unregisterAvailabilityObserver(self)
        handler = nil
        Task { await reader.clear() }
    }

    nonisolated public func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in self?.handler?(.changed) }
    }

    nonisolated public func photoLibraryDidBecomeUnavailable(_ photoLibrary: PHPhotoLibrary) {
        Task { @MainActor [weak self] in self?.handler?(.unavailable) }
    }

    nonisolated public static func metadataFetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.includeHiddenAssets = false
        options.includeAllBurstAssets = true
        return options
    }
}

// PhotoKit enumeration and sorting stay off MainActor. Only value metadata crosses back.
private actor MetadataReader {
    private var result: PHFetchResult<PHAsset>?

    func fetch() throws -> [AssetMetadata] {
        let library = PHPhotoLibrary.shared()
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { throw ReadFailure.noAccess }
        if let reason = library.unavailabilityReason { throw reason }
        let fetched = PHAsset.fetchAssets(with: PhotoKitLibrary.metadataFetchOptions())
        var records: [AssetMetadata] = []
        records.reserveCapacity(fetched.count)
        fetched.enumerateObjects { asset, _, _ in
            if let record = AssetMetadata(asset: asset) { records.append(record) }
        }
        if let reason = library.unavailabilityReason { throw reason }
        result = fetched
        return records
    }

    func clear() { result = nil }
}

private enum ReadFailure: LocalizedError {
    case noAccess
    var errorDescription: String? { "照片库访问权限已失效。" }
}
