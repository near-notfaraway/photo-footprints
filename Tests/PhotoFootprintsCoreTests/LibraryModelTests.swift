import Photos
import Testing
@testable import PhotoFootprintsCore

@MainActor
struct LibraryModelTests {
    @Test func successfulRefreshInvalidatesMediaEvenWhenMetadataIsUnchanged() async {
        let library = SyntheticLibrary(status: .authorized)
        library.records = [record("same")]
        let model = LibraryModel(library: library)
        await model.refresh()
        #expect(model.revision == 1)
        await model.handle(.changed)
        #expect(model.revision == 2)
        library.failure = SyntheticFailure()
        await model.refresh()
        #expect(model.revision == 2)
    }
    @Test func launchDoesNotRequestOrReadWithoutAuthorization() async {
        let library = SyntheticLibrary()
        let model = LibraryModel(library: library)
        await model.refresh()
        #expect(model.authorization == .notDetermined)
        #expect(model.state == .idle)
        #expect(model.assets.isEmpty)
        #expect(library.requests == 0)
        #expect(library.fetches == 0)
        #expect(!library.observing)
    }

    @Test func deniedAndRestrictedNeverFetchOrRequestAgain() async {
        for status in [PHAuthorizationStatus.denied, .restricted] {
            let library = SyntheticLibrary(status: status)
            let model = LibraryModel(library: library)
            await model.refresh()
            await model.requestAccess()
            #expect(model.authorization == status)
            #expect(model.state == .idle)
            #expect(model.assets.isEmpty)
            #expect(library.requests == 0)
            #expect(library.fetches == 0)
            #expect(!library.observing)
        }
    }

    @Test func grantedRequestReadsAndObservesMetadata() async {
        let library = SyntheticLibrary()
        library.requestResult = .authorized
        library.records = [record("b"), record("a")]
        let model = LibraryModel(library: library)
        await model.requestAccess()
        #expect(library.requests == 1)
        #expect(model.authorization == .authorized)
        #expect(model.state == .ready)
        #expect(model.assets.map(\.id) == ["a", "b"])
        #expect(library.observing)
        #expect(!model.isRequestingAuthorization)
    }

    @Test func refusedRequestKeepsMetadataUnread() async {
        for result in [PHAuthorizationStatus.denied, .restricted, .notDetermined] {
            let library = SyntheticLibrary()
            library.requestResult = result
            let model = LibraryModel(library: library)
            await model.requestAccess()
            #expect(library.requests == 1)
            #expect(model.authorization == result)
            #expect(library.fetches == 0)
            #expect(model.assets.isEmpty)
            #expect(!model.isRequestingAuthorization)
        }
    }

    @Test func existingAuthorizedAndLimitedAccessReadWithoutPrompt() async {
        for status in [PHAuthorizationStatus.authorized, .limited] {
            let library = SyntheticLibrary(status: status)
            let model = LibraryModel(library: library)
            await model.refresh()
            #expect(model.authorization == status)
            #expect(model.state == .ready)
            #expect(library.requests == 0)
            #expect(library.fetches == 1)
            #expect(library.observing)
        }
    }

    @Test func libraryChangesReplaceRemovedOrChangedMetadata() async {
        let library = SyntheticLibrary(status: .authorized)
        library.records = [record("old")]
        let model = LibraryModel(library: library)
        await model.refresh()
        library.records = [record("new")]
        await model.handle(.changed)
        #expect(model.assets.map(\.id) == ["new"])
        #expect(library.fetches == 2)
    }

    @Test func unavailableLibraryPausesAndRecoversOnRefresh() async {
        let library = SyntheticLibrary(status: .authorized)
        library.records = [record("old")]
        let model = LibraryModel(library: library)
        await model.refresh()
        library.unavailabilityReason = "Synthetic system library unavailable"
        await model.handle(.unavailable)
        #expect(model.state == .unavailable("Synthetic system library unavailable"))
        #expect(model.assets.isEmpty)
        #expect(!library.observing)
        await model.refresh()
        #expect(library.fetches == 1)
        library.unavailabilityReason = nil
        library.records = [record("recovered")]
        await model.refresh()
        #expect(model.assets.map(\.id) == ["recovered"])
        #expect(model.state == .ready)
        #expect(library.observing)
    }

    @Test func revocationClearsPreviouslyAccessibleMetadata() async {
        let library = SyntheticLibrary(status: .authorized)
        library.records = [record("old")]
        let model = LibraryModel(library: library)
        await model.refresh()
        library.authorizationStatus = .denied
        await model.refresh()
        #expect(model.authorization == .denied)
        #expect(model.assets.isEmpty)
        #expect(!library.observing)
        #expect(library.fetches == 1)
    }

    @Test func fetchErrorIsNotReportedAsAnEmptySuccessfulLibrary() async {
        let library = SyntheticLibrary(status: .authorized)
        library.failure = SyntheticFailure()
        let model = LibraryModel(library: library)
        await model.refresh()
        guard case .unavailable = model.state else {
            Issue.record("Fetch failure must be visible, not a successful empty list")
            return
        }
        #expect(model.assets.isEmpty)
    }

    @Test func readFinishingAfterUnavailabilityCannotRepopulateTheList() async {
        let library = SyntheticLibrary(status: .authorized)
        library.suspendFetch = true
        let model = LibraryModel(library: library)
        let loading = Task { await model.refresh() }
        for _ in 0..<10_000 {
            if library.pendingFetch != nil { break }
            await Task.yield()
        }
        guard library.pendingFetch != nil else {
            await loading.value
            Issue.record("Authorized refresh did not start its metadata read")
            return
        }
        library.unavailabilityReason = "Unavailable during fetch"
        await model.handle(.unavailable)
        library.pendingFetch?.resume(returning: [record("stale")])
        library.pendingFetch = nil
        await loading.value
        #expect(model.assets.isEmpty)
        #expect(model.state == .unavailable("Unavailable during fetch"))
    }

    @Test func olderReadCannotOverwriteACompletedNewerRefresh() async {
        let library = SyntheticLibrary(status: .authorized)
        library.suspendFetch = true
        let model = LibraryModel(library: library)
        let oldRead = Task { await model.refresh() }
        for _ in 0..<10_000 {
            if library.pendingFetch != nil { break }
            await Task.yield()
        }
        guard let pending = library.pendingFetch else {
            await oldRead.value
            Issue.record("Authorized refresh did not read metadata")
            return
        }
        library.pendingFetch = nil
        library.suspendFetch = false
        library.records = [record("new")]
        await model.refresh()
        pending.resume(returning: [record("old")])
        await oldRead.value
        #expect(model.assets.map(\.id) == ["new"])
        #expect(model.state == .ready)
    }

    @Test func repeatedAccessClickDoesNotStartTwoSystemRequests() async {
        let library = SyntheticLibrary()
        library.suspendAuthorization = true
        let model = LibraryModel(library: library)
        let first = Task { await model.requestAccess() }
        for _ in 0..<10_000 {
            if library.pendingAuthorization != nil { break }
            await Task.yield()
        }
        guard let pending = library.pendingAuthorization else {
            await first.value
            Issue.record("Explicit access did not start authorization")
            return
        }
        #expect(model.isRequestingAuthorization)
        await model.requestAccess()
        #expect(library.requests == 1)
        pending.resume(returning: .authorized)
        library.pendingAuthorization = nil
        await first.value
        #expect(model.authorization == .authorized)
        #expect(model.state == .ready)
        #expect(!model.isRequestingAuthorization)
    }

    private func record(_ id: String) -> AssetMetadata {
        AssetMetadata(id: id, mediaType: .image, capturedAt: nil, coordinate: nil,
                      pixelWidth: 100, pixelHeight: 100, duration: 0)!
    }
}

private struct SyntheticFailure: Error {}

@MainActor
private final class SyntheticLibrary: PhotoLibraryAccess {
    var authorizationStatus: PHAuthorizationStatus
    var unavailabilityReason: String?
    var requestResult: PHAuthorizationStatus = .authorized
    var records: [AssetMetadata] = []
    var failure: (any Error)?
    var requests = 0
    var fetches = 0
    var observing = false
    var suspendFetch = false
    var pendingFetch: CheckedContinuation<[AssetMetadata], any Error>?
    var suspendAuthorization = false
    var pendingAuthorization: CheckedContinuation<PHAuthorizationStatus, Never>?

    init(status: PHAuthorizationStatus = .notDetermined) {
        authorizationStatus = status
    }

    func requestAuthorization() async -> PHAuthorizationStatus {
        requests += 1
        if suspendAuthorization {
            requestResult = await withCheckedContinuation { pendingAuthorization = $0 }
        }
        authorizationStatus = requestResult
        return requestResult
    }

    func fetchMetadata() async throws -> [AssetMetadata] {
        fetches += 1
        if suspendFetch {
            return try await withCheckedThrowingContinuation { pendingFetch = $0 }
        }
        if let failure { throw failure }
        return records
    }

    func startObserving(_ handler: @escaping @MainActor @Sendable (LibraryEvent) -> Void) {
        observing = true
    }

    func stopObserving() { observing = false }
}
