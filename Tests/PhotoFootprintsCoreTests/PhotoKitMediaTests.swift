import AppKit
import AVFoundation
import Photos
import Testing
@testable import PhotoFootprintsCore

@MainActor
struct PhotoKitMediaTests {
    @Test func thumbnailsAndOrdinaryImagesRequestCurrentDisplayedPixels() async {
        let manager = SyntheticImageManager()
        let requests = PhotoKitMediaRequests(manager: manager, asset: { _ in SyntheticMediaAsset() })
        for kind in [MediaKind.photo, .livePhoto, .video] {
            let id = requests.request(target(kind, thumbnail: true)) { _ in }
            #expect(id == 11)
            #expect(manager.imageOptions?.version == .current)
            #expect(manager.imageOptions?.deliveryMode == .opportunistic)
            #expect(manager.imageOptions?.isNetworkAccessAllowed == true)
            #expect(manager.imageOptions?.isSynchronous == false)
            #expect(manager.imageOptions?.progressHandler != nil)
            #expect(manager.size == CGSize(width: 160, height: 120))
            #expect(manager.mode == .aspectFit)
        }
        _ = requests.request(target(.photo, thumbnail: false)) { _ in }
        #expect(manager.imageOptions?.version == .current)
        #expect(manager.liveCalls == 0)
        #expect(manager.videoCalls == 0)
        requests.cancel(11)
        #expect(manager.cancelled == [11])
    }

    @Test func liveAndVideoUseNativeRequestsWithCurrentVersionAndNetworkProgress() {
        let manager = SyntheticImageManager()
        let requests = PhotoKitMediaRequests(manager: manager, asset: { _ in SyntheticMediaAsset() })
        #expect(requests.request(target(.livePhoto)) { _ in } == 12)
        #expect(manager.liveOptions?.version == .current)
        #expect(manager.liveOptions?.deliveryMode == .opportunistic)
        #expect(manager.liveOptions?.isNetworkAccessAllowed == true)
        #expect(manager.liveOptions?.progressHandler != nil)
        #expect(requests.request(target(.video)) { _ in } == 13)
        #expect(manager.videoOptions?.version == .current)
        #expect(manager.videoOptions?.isNetworkAccessAllowed == true)
        #expect(manager.videoOptions?.progressHandler != nil)
        #expect(manager.liveCalls == 1)
        #expect(manager.videoCalls == 1)
        #expect(manager.imageCalls == 0)
    }

    @Test func synchronousEmptyDegradedLiveWaitsForFinalResult() async throws {
        let manager = SyntheticImageManager()
        manager.synchronousLive = true
        let requests = PhotoKitMediaRequests(manager: manager, asset: { _ in SyntheticMediaAsset() })
        let loader = MediaLoader(requests: requests)
        loader.load(target(.livePhoto))
        await settle()
        #expect(loader.isLoading)
        #expect(loader.error == nil)
        manager.liveHandler?(nil, [PHImageResultIsDegradedKey: false])
        await settle()
        #expect(!loader.isLoading)
        #expect(loader.error != nil)
        loader.stop()
        #expect(manager.cancelled == [12])
    }

    @Test func backgroundProgressAndResultArriveOnMainActor() async throws {
        let manager = SyntheticImageManager()
        let requests = PhotoKitMediaRequests(manager: manager, asset: { _ in SyntheticMediaAsset() })
        let loader = MediaLoader(requests: requests)
        loader.load(target(.photo))
        await Task.detached {
            var stop = ObjCBool(false)
            manager.imageOptions?.progressHandler?(0.4, nil, &stop, nil)
            manager.imageHandler?(NSImage(size: CGSize(width: 10, height: 10)),
                                  [PHImageResultIsDegradedKey: true])
        }.value
        await settle()
        #expect(loader.progress == 0.4)
        #expect(loader.content?.image != nil)
        #expect(loader.isLoading)
        manager.imageHandler?(nil, [PHImageErrorKey: NSError(domain: "synthetic", code: 1)])
        await settle()
        #expect(loader.error != nil)
        #expect(!loader.isLoading)
    }

    @Test func videoItemFailureCancellationAndMissingAssetStayResourceScoped() async {
        let manager = SyntheticImageManager()
        let requests = PhotoKitMediaRequests(manager: manager, asset: { _ in SyntheticMediaAsset() })
        let loader = MediaLoader(requests: requests)
        loader.load(target(.video))
        let item = AVPlayerItem(asset: AVMutableComposition())
        manager.videoHandler?(item, nil)
        await settle()
        if case .video(let loaded) = loader.content { #expect(loaded === item) }
        else { Issue.record("Native player item was not consumed") }
        loader.load(target(.video))
        manager.videoHandler?(nil, [PHImageCancelledKey: true])
        await settle()
        #expect(loader.error == nil)
        #expect(!loader.isLoading)
        loader.load(target(.video))
        manager.videoHandler?(nil, [PHImageResultIsInCloudKey: true])
        await settle()
        #expect(loader.error != nil)
        let missing = MediaLoader(requests: PhotoKitMediaRequests(manager: manager, asset: { _ in nil }))
        missing.load(target(.photo))
        await settle()
        #expect(missing.error != nil)
        #expect(missing.target?.assetID == "synthetic")
    }

    private func target(_ kind: MediaKind, thumbnail: Bool = false) -> MediaTarget {
        MediaTarget(assetID: "synthetic", kind: kind, pixelSize: CGSize(width: 160, height: 120), thumbnail: thumbnail)
    }
    private func settle() async { try? await Task.sleep(for: .milliseconds(20)) }
}

private final class SyntheticMediaAsset: PHAsset, @unchecked Sendable {}

// All mutation is sequential in these tests; one awaited task emits immutable callbacks.
private final class SyntheticImageManager: PHImageManager, @unchecked Sendable {
    nonisolated(unsafe) var imageOptions: PHImageRequestOptions?
    nonisolated(unsafe) var liveOptions: PHLivePhotoRequestOptions?
    nonisolated(unsafe) var videoOptions: PHVideoRequestOptions?
    nonisolated(unsafe) var size: CGSize?
    nonisolated(unsafe) var mode: PHImageContentMode?
    nonisolated(unsafe) var imageCalls = 0
    nonisolated(unsafe) var liveCalls = 0
    nonisolated(unsafe) var videoCalls = 0
    nonisolated(unsafe) var cancelled: [PHImageRequestID] = []
    nonisolated(unsafe) var synchronousLive = false
    nonisolated(unsafe) var imageHandler: ((NSImage?, [AnyHashable: Any]?) -> Void)?
    nonisolated(unsafe) var liveHandler: ((PHLivePhoto?, [AnyHashable: Any]?) -> Void)?
    nonisolated(unsafe) var videoHandler: ((AVPlayerItem?, [AnyHashable: Any]?) -> Void)?

    override func requestImage(for asset: PHAsset, targetSize: CGSize, contentMode: PHImageContentMode,
                               options: PHImageRequestOptions?,
                               resultHandler: @escaping (NSImage?, [AnyHashable: Any]?) -> Void) -> PHImageRequestID {
        imageCalls += 1; size = targetSize; mode = contentMode; imageOptions = options; imageHandler = resultHandler
        return 11
    }
    override func requestLivePhoto(for asset: PHAsset, targetSize: CGSize, contentMode: PHImageContentMode,
                                   options: PHLivePhotoRequestOptions?,
                                   resultHandler: @escaping (PHLivePhoto?, [AnyHashable: Any]?) -> Void) -> PHImageRequestID {
        liveCalls += 1; size = targetSize; mode = contentMode; liveOptions = options; liveHandler = resultHandler
        if synchronousLive { resultHandler(nil, [PHImageResultIsDegradedKey: true]) }
        return 12
    }
    override func requestPlayerItem(forVideo asset: PHAsset, options: PHVideoRequestOptions?,
                                    resultHandler: @escaping (AVPlayerItem?, [AnyHashable: Any]?) -> Void) -> PHImageRequestID {
        videoCalls += 1; videoOptions = options; videoHandler = resultHandler
        return 13
    }
    override func cancelImageRequest(_ requestID: PHImageRequestID) { cancelled.append(requestID) }
}
