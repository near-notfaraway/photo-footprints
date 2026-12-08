import Photos

@MainActor
public final class PhotoKitMediaRequests: MediaRequesting {
    private let manager: PHImageManager
    private let asset: (String) -> PHAsset?
    public init(manager: PHImageManager = .default(),
                asset: @escaping (String) -> PHAsset? = {
                    PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject
                }) {
        self.manager = manager
        self.asset = asset
    }
    public func request(_ target: MediaTarget, receive: @escaping @MainActor @Sendable (MediaEvent) -> Void) -> PHImageRequestID {
        guard let asset = asset(target.assetID) else {
            receive(.failure("暂时无法访问这条资源。请刷新照片库或重试。"))
            return PHInvalidImageRequestID
        }
        return Self.request(manager: manager, asset: asset, target: target, receive: receive)
    }
    public func cancel(_ id: PHImageRequestID) { manager.cancelImageRequest(id) }

    // Create callbacks outside MainActor: PhotoKit may invoke them on arbitrary queues.
    private nonisolated static func request(manager: PHImageManager, asset: PHAsset, target: MediaTarget,
                                           receive: @escaping @MainActor @Sendable (MediaEvent) -> Void) -> PHImageRequestID {
        let progress: PHAssetImageProgressHandler = { fraction, error, _, _ in
            Self.deliver(error.map { .failure($0.localizedDescription) } ?? .progress(fraction), to: receive)
        }
        if target.thumbnail || target.kind == .photo {
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isSynchronous = false
            options.isNetworkAccessAllowed = true
            options.progressHandler = progress
            return manager.requestImage(for: asset, targetSize: target.pixelSize, contentMode: .aspectFit,
                                        options: options) { image, info in
                Self.report(image.map(MediaContent.image), info: info, to: receive)
            }
        }
        if target.kind == .livePhoto {
            let options = PHLivePhotoRequestOptions()
            options.version = .current
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            options.progressHandler = progress
            return manager.requestLivePhoto(for: asset, targetSize: target.pixelSize, contentMode: .aspectFit,
                                            options: options) { photo, info in
                Self.report(photo.map(MediaContent.livePhoto), info: info, to: receive)
            }
        }
        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .automatic
        options.isNetworkAccessAllowed = true
        options.progressHandler = progress
        return manager.requestPlayerItem(forVideo: asset, options: options) { item, info in
            Self.report(item.map(MediaContent.video), info: info, to: receive)
        }
    }
    private nonisolated static func report(_ content: MediaContent?, info: [AnyHashable: Any]?,
                                          to receive: @escaping @MainActor @Sendable (MediaEvent) -> Void) {
        if info?[PHImageCancelledKey] as? Bool == true {
            deliver(.cancelled, to: receive)
        } else if let error = info?[PHImageErrorKey] as? Error {
            deliver(.failure(error.localizedDescription), to: receive)
        } else {
            let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
            if let content {
                deliver(.content(content, degraded: degraded), to: receive)
            } else if !degraded {
                deliver(.failure("未能加载这条资源。请检查 iCloud 同步和网络后重试。"), to: receive)
            }
        }
    }
    private nonisolated static func deliver(_ event: MediaEvent,
                                           to receive: @escaping @MainActor @Sendable (MediaEvent) -> Void) {
        Task { @MainActor in receive(event) }
    }
}
