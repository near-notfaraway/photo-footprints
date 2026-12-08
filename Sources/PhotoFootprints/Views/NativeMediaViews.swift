import AVKit
import PhotosUI
import SwiftUI

struct LivePhotoNativeView: NSViewRepresentable {
    let photo: PHLivePhoto?
    let playback: Bool
    let muted: Bool
    var began: () -> Void = {}
    let ended: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PHLivePhotoView { PHLivePhotoView() }
    func updateNSView(_ view: PHLivePhotoView, context: Context) { context.coordinator.update(view, parent: self) }
    static func dismantleNSView(_ view: PHLivePhotoView, coordinator: Coordinator) {
        coordinator.parent = nil
        view.delegate = nil
        view.stopPlayback()
        view.livePhoto = nil
    }

    @MainActor final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        var parent: LivePhotoNativeView?
        private var playing = false
        // Keep native playback and the explicit play/stop controls in sync.
        func update(_ view: PHLivePhotoView, parent: LivePhotoNativeView) {
            self.parent = parent
            view.delegate = self
            view.contentMode = .aspectFit
            view.audioVolume = 1
            view.isMuted = parent.muted
            if view.livePhoto !== parent.photo {
                view.stopPlayback()
                playing = false
                view.livePhoto = parent.photo
            }
            if parent.playback, !playing, parent.photo != nil {
                playing = true
                view.startPlayback(with: .full)
            } else if !parent.playback, playing {
                playing = false
                view.stopPlayback()
            }
        }
        func livePhotoView(_ livePhotoView: PHLivePhotoView, willBeginPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            playing = true
            parent?.began()
        }
        func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            playing = false
            parent?.ended()
        }
    }
}

struct VideoNativeView: NSViewRepresentable {
    let item: AVPlayerItem
    let failure: @MainActor @Sendable (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AVPlayerView { AVPlayerView() }
    func updateNSView(_ view: AVPlayerView, context: Context) { context.coordinator.update(view, parent: self) }
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.stop()
        view.player = nil
    }

    @MainActor final class Coordinator {
        private let player = AVPlayer()
        private var observation: NSKeyValueObservation?
        private var generation = 0
        func update(_ view: AVPlayerView, parent: VideoNativeView) {
            view.controlsStyle = .inline
            view.videoGravity = .resizeAspect
            view.player = player
            guard player.currentItem !== parent.item else { return }
            stop()
            player.replaceCurrentItem(with: parent.item)
            let current = generation
            observation = Self.observeFailure(parent.item) { [weak self] message in
                guard let self, self.generation == current else { return }
                parent.failure(message)
            }
        }
        func stop() {
            generation += 1
            observation = nil
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        private nonisolated static func observeFailure(_ item: AVPlayerItem,
                                                       receive: @escaping @MainActor @Sendable (String) -> Void) -> NSKeyValueObservation {
            item.observe(\.status, options: [.initial, .new]) { item, _ in
                guard item.status == .failed else { return }
                let message = item.error?.localizedDescription ?? "视频无法播放，请重试。"
                Task { @MainActor in receive(message) }
            }
        }
    }
}
