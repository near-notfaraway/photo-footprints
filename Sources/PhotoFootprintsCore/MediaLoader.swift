import AppKit
import AVFoundation
import Observation
import Photos

public struct MediaTarget: Equatable, Sendable {
    public let assetID: String
    public let kind: MediaKind
    public let pixelSize: CGSize
    public let thumbnail: Bool
    public let revision: Int
    public init(assetID: String, kind: MediaKind, pixelSize: CGSize, thumbnail: Bool, revision: Int = 0) {
        self.assetID = assetID; self.kind = kind; self.pixelSize = pixelSize; self.thumbnail = thumbnail
        self.revision = revision
    }
}

// Native objects cross PhotoKit's callback queue only to be consumed on MainActor.
public enum MediaContent: @unchecked Sendable {
    case image(NSImage), livePhoto(PHLivePhoto), video(AVPlayerItem)
    public var image: NSImage? { if case .image(let value) = self { return value }; return nil }
}

public enum MediaEvent: Sendable {
    case content(MediaContent, degraded: Bool)
    case progress(Double)
    case failure(String)
    case cancelled
}

@MainActor
public protocol MediaRequesting: AnyObject {
    func request(_ target: MediaTarget, receive: @escaping @MainActor @Sendable (MediaEvent) -> Void) -> PHImageRequestID
    func cancel(_ id: PHImageRequestID)
}

@Observable @MainActor
public final class MediaLoader {
    public private(set) var target: MediaTarget?
    public private(set) var content: MediaContent?
    public private(set) var progress = 0.0
    public private(set) var error: String?
    public private(set) var isLoading = false
    private let requests: any MediaRequesting
    private var requestID: PHImageRequestID?
    private var generation = 0

    public init(requests: any MediaRequesting) { self.requests = requests }
    public func load(_ target: MediaTarget) {
        stop()
        self.target = target
        isLoading = true
        let current = generation
        let id = requests.request(target) { [weak self] event in
            guard let self, self.generation == current, self.isLoading else { return }
            self.consume(event)
        }
        // Opportunistic PhotoKit callbacks can finish before request() returns.
        if id != PHInvalidImageRequestID {
            if generation == current, isLoading { requestID = id }
            else if generation != current || error != nil { requests.cancel(id) }
        }
    }
    public func retry() {
        guard error != nil, let target else { return }
        load(target)
    }
    public func stop() {
        generation += 1
        if let requestID { requests.cancel(requestID) }
        requestID = nil
        target = nil
        content = nil
        progress = 0
        error = nil
        isLoading = false
    }
    private func consume(_ event: MediaEvent) {
        switch event {
        case .progress(let fraction):
            if fraction.isFinite { progress = max(progress, min(1, max(0, fraction))) }
        case .content(let value, let degraded):
            content = value
            if !degraded { progress = 1; isLoading = false; requestID = nil }
        case .failure(let message):
            error = message
            isLoading = false
            content = nil
            if let requestID { requests.cancel(requestID) }
            requestID = nil
        case .cancelled:
            isLoading = false
            requestID = nil
        }
    }
}
