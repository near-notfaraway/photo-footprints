import AppKit
import AVFoundation
import Photos
import Testing
@testable import PhotoFootprintsCore

@MainActor
struct MediaTests {
    @Test func closingViewerPreservesCityTimeAndRouteSelection() {
        var state = BrowsingState()
        let city = CityID(countryCode: "CN", entityID: "test", administrativeArea: "广东", locality: "广州")!
        state.selectCity(city)
        state.selectTime(.range(Day(2025, 1, 1), Day(2025, 1, 2)))
        state.toggleRoute()
        state.selectStop(RouteStop(number: 1, cityID: city, assetIDs: ["a", "b"],
                                   start: Date(), end: Date()))
        let before = state
        state.viewAsset("a")
        #expect(state.selectedAssetID == "a")
        state.closeViewer()
        #expect(state.takeViewerReturnID(orderedIDs: ["a", "b"]) == "a")
        #expect(state == before)
    }

    @Test func viewerMovesInSuppliedListOrderWithoutWrapping() {
        var state = BrowsingState()
        state.viewAsset("b")
        #expect(state.adjacentAssetID(by: 1, orderedIDs: ["c", "b", "a"]) == "a")
        #expect(state.adjacentAssetID(by: -1, orderedIDs: ["c", "b", "a"]) == "c")
        state.viewAsset("a")
        #expect(state.adjacentAssetID(by: 1, orderedIDs: ["c", "b", "a"]) == nil)
        #expect(state.adjacentAssetID(by: -1, orderedIDs: []) == nil)
    }

    @Test func viewerKeepsAnOpenAssetAndFindsLiveNeighborsAfterFiltering() {
        var state = BrowsingState()
        state.viewAsset("b", orderedIDs: ["a", "b", "c", "d", "e"])
        #expect(state.selectedAssetID == "b")
        #expect(state.adjacentAssetID(by: 1, orderedIDs: ["e", "a", "d"]) == "d")
        #expect(state.adjacentAssetID(by: -1, orderedIDs: ["e", "a", "d"]) == "a")
        state.viewAsset("d")
        #expect(state.adjacentAssetID(by: -1, orderedIDs: ["e", "a", "d"]) == "a")
        state.closeViewer()
        #expect(state.takeViewerReturnID(orderedIDs: ["e", "a", "d"]) == "a")
        #expect(state.takeViewerReturnID(orderedIDs: ["e", "a", "d"]) == nil)
    }

    @Test func closingViewerReturnsToOpeningRowEvenAfterVisitingAnotherAsset() {
        var state = BrowsingState()
        state.viewAsset("b", orderedIDs: ["a", "b", "c"])
        state.viewAsset("c")
        state.closeViewer()
        #expect(state.takeViewerReturnID(orderedIDs: ["c", "b", "a"]) == "b")
    }

    @Test func onlySuccessfulLibrarySnapshotConfirmsResourceRemoval() {
        var state = BrowsingState()
        state.viewAsset("a")
        state.reconcileViewer(assetIDs: [], libraryReady: false)
        #expect(state.selectedAssetID == "a")
        state.reconcileViewer(assetIDs: ["a"], libraryReady: true)
        #expect(state.selectedAssetID == "a")
        state.reconcileViewer(assetIDs: ["b"], libraryReady: true)
        #expect(state.selectedAssetID == nil)
    }

    @Test func degradedUpdatesProgressAndFullImageAreConsumed() throws {
        let requests = FakeMediaRequests()
        let loader = MediaLoader(requests: requests)
        loader.load(target("a"))
        #expect(loader.isLoading)
        let preview = NSImage(size: NSSize(width: 10, height: 10))
        let full = NSImage(size: NSSize(width: 20, height: 20))
        requests.send(.progress(0.6))
        requests.send(.content(.image(preview), degraded: true))
        #expect(loader.progress == 0.6)
        #expect(try #require(loader.content).image === preview)
        #expect(loader.isLoading)
        requests.send(.content(.image(full), degraded: false))
        #expect(try #require(loader.content).image === full)
        #expect(!loader.isLoading)
        requests.send(.content(.image(preview), degraded: true))
        #expect(try #require(loader.content).image === full)
    }

    @Test func switchingAndClosingCancelAndIgnoreLateCallbacks() {
        let requests = FakeMediaRequests()
        let loader = MediaLoader(requests: requests)
        loader.load(target("a"))
        loader.load(target("b", kind: .video))
        #expect(requests.cancelled == [1])
        requests.send(.failure("old failure"), index: 0)
        #expect(loader.error == nil)
        let item = AVPlayerItem(asset: AVMutableComposition())
        requests.send(.content(.video(item), degraded: false))
        if case .video(let loaded) = loader.content { #expect(loaded === item) }
        else { Issue.record("Video item was not consumed") }
        loader.load(target("c", kind: .livePhoto))
        loader.stop()
        #expect(requests.cancelled == [1, 3])
        requests.send(.content(.image(NSImage()), degraded: false))
        #expect(loader.content == nil)
        #expect(loader.target == nil)
        #expect(!loader.isLoading)
    }

    @Test func failureRetryUsesOnlyCurrentResourceAndResetsProgress() {
        let requests = FakeMediaRequests()
        let loader = MediaLoader(requests: requests)
        loader.load(target("a"))
        requests.send(.progress(0.7))
        requests.send(.failure("download failed"))
        #expect(loader.error == "download failed")
        #expect(!loader.isLoading)
        loader.retry()
        #expect(requests.targets.map(\.assetID) == ["a", "a"])
        #expect(loader.error == nil)
        #expect(loader.progress == 0)
        loader.load(target("b"))
        requests.send(.failure("late"), index: 1)
        #expect(loader.error == nil)
        #expect(loader.target?.assetID == "b")
    }

    @Test func synchronousCompletionDoesNotRetainCompletedRequest() {
        let requests = FakeMediaRequests()
        requests.immediate = .content(.image(NSImage()), degraded: false)
        let loader = MediaLoader(requests: requests)
        loader.load(target("a"))
        #expect(loader.content != nil)
        #expect(!loader.isLoading)
        loader.stop()
        #expect(requests.cancelled.isEmpty)
    }

    @Test func cancellationIsNotAnErrorAndProgressCannotRegress() {
        let requests = FakeMediaRequests()
        let loader = MediaLoader(requests: requests)
        loader.load(target("a"))
        requests.send(.progress(0.8))
        requests.send(.progress(0.2))
        #expect(loader.progress == 0.8)
        requests.send(.cancelled)
        #expect(loader.error == nil)
        #expect(!loader.isLoading)
    }

    @Test func failureCancelsPendingDownloadAndReleasesPreview() {
        let requests = FakeMediaRequests()
        let loader = MediaLoader(requests: requests)
        loader.load(target("a"))
        requests.send(.content(.image(NSImage()), degraded: true))
        requests.send(.failure("network failed"))
        #expect(requests.cancelled == [1])
        #expect(loader.content == nil)
        requests.send(.content(.image(NSImage()), degraded: false))
        #expect(loader.content == nil)
    }

    @Test func synchronousFailureCancelsReturnedRequestWithoutRetainingIt() {
        let requests = FakeMediaRequests()
        requests.immediate = .failure("failed before request returned")
        let loader = MediaLoader(requests: requests)
        loader.load(target("a"))
        #expect(requests.cancelled == [1])
        loader.stop()
        #expect(requests.cancelled == [1])
    }

    private func target(_ id: String, kind: MediaKind = .photo) -> MediaTarget {
        MediaTarget(assetID: id, kind: kind, pixelSize: CGSize(width: 800, height: 600), thumbnail: false)
    }
}

@MainActor
private final class FakeMediaRequests: MediaRequesting {
    var targets: [MediaTarget] = []
    var callbacks: [@MainActor @Sendable (MediaEvent) -> Void] = []
    var cancelled: [PHImageRequestID] = []
    var immediate: MediaEvent?

    func request(_ target: MediaTarget, receive: @escaping @MainActor @Sendable (MediaEvent) -> Void) -> PHImageRequestID {
        targets.append(target)
        callbacks.append(receive)
        if let immediate { receive(immediate) }
        return PHImageRequestID(targets.count)
    }
    func cancel(_ id: PHImageRequestID) { cancelled.append(id) }
    func send(_ event: MediaEvent, index: Int? = nil) {
        let position = index ?? (callbacks.count - 1)
        guard callbacks.indices.contains(position) else {
            Issue.record("Media request did not install a callback")
            return
        }
        callbacks[position](event)
    }
}
