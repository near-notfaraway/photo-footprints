import AppKit
import AVKit
import PhotosUI
import Testing
@testable import PhotoFootprints

@MainActor
struct NativeMediaTests {
    @Test func livePhotoViewHasNativeAspectFitSoundAndDelegate() {
        let parent = LivePhotoNativeView(photo: nil, playback: false, muted: true, ended: {})
        let coordinator = parent.makeCoordinator()
        let view = PHLivePhotoView()
        coordinator.update(view, parent: parent)
        #expect(view.contentMode == .aspectFit)
        #expect(view.isMuted)
        #expect(view.audioVolume == 1)
        #expect(view.delegate === coordinator)
        coordinator.update(view, parent: LivePhotoNativeView(photo: nil, playback: false, muted: false, ended: {}))
        #expect(!view.isMuted)
        LivePhotoNativeView.dismantleNSView(view, coordinator: coordinator)
        #expect(view.livePhoto == nil)
        #expect(view.delegate == nil)
    }

    @Test func nativeLiveCompletionCallsCurrentEndHandler() {
        var ends = 0
        let parent = LivePhotoNativeView(photo: nil, playback: false, muted: false, ended: { ends += 1 })
        let coordinator = parent.makeCoordinator()
        coordinator.update(PHLivePhotoView(), parent: parent)
        coordinator.livePhotoView(PHLivePhotoView(), didEndPlaybackWith: .full)
        #expect(ends == 1)
    }

    @Test func videoUsesSystemControlsAndReleasesPlayerItemOnDismantle() {
        let item = AVPlayerItem(asset: AVMutableComposition())
        let parent = VideoNativeView(item: item, failure: { _ in })
        let coordinator = parent.makeCoordinator()
        let view = AVPlayerView()
        coordinator.update(view, parent: parent)
        #expect(view.controlsStyle == .inline)
        #expect(view.videoGravity == .resizeAspect)
        #expect(view.player?.currentItem === item)
        let player = view.player
        coordinator.update(view, parent: parent)
        #expect(view.player === player)
        VideoNativeView.dismantleNSView(view, coordinator: coordinator)
        #expect(player?.rate == 0)
        #expect(player?.currentItem == nil)
        #expect(view.player == nil)
    }

    @Test func nativeVideoReadFailureReturnsToCurrentResource() async throws {
        let item = AVPlayerItem(url: URL(fileURLWithPath: "/tmp/photo-footprints-m3-implementation-001/nonexistent-video.mov"))
        var errors: [String] = []
        let parent = VideoNativeView(item: item, failure: { errors.append($0) })
        let coordinator = parent.makeCoordinator()
        let view = AVPlayerView()
        coordinator.update(view, parent: parent)
        defer { VideoNativeView.dismantleNSView(view, coordinator: coordinator) }
        for _ in 0..<100 {
            if !errors.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!errors.isEmpty)
    }
}
