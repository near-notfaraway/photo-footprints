import Observation
import Photos

public enum LibraryEvent: Sendable {
    case changed
    case unavailable
}

@MainActor
public protocol PhotoLibraryAccess: AnyObject {
    var authorizationStatus: PHAuthorizationStatus { get }
    var unavailabilityReason: String? { get }
    func requestAuthorization() async -> PHAuthorizationStatus
    func fetchMetadata() async throws -> [AssetMetadata]
    func startObserving(_ handler: @escaping @MainActor @Sendable (LibraryEvent) -> Void)
    func stopObserving()
}

public enum LibraryState: Equatable {
    case idle
    case loading
    case ready
    case unavailable(String)
}

@Observable @MainActor
public final class LibraryModel {
    public private(set) var authorization: PHAuthorizationStatus = .notDetermined
    public private(set) var state: LibraryState = .idle
    public private(set) var assets: [AssetMetadata] = []
    public private(set) var revision = 0
    public private(set) var isRequestingAuthorization = false
    private let library: any PhotoLibraryAccess
    private var generation = 0

    public init(library: any PhotoLibraryAccess) { self.library = library }

    public func refresh() async {
        generation += 1
        let current = generation
        authorization = library.authorizationStatus
        guard authorization == .authorized || authorization == .limited else {
            library.stopObserving()
            assets = []
            state = .idle
            return
        }
        if let reason = library.unavailabilityReason {
            pause(reason)
            return
        }
        library.startObserving { [weak self] event in
            Task { await self?.handle(event) }
        }
        state = .loading
        do {
            let records = try await library.fetchMetadata()
            let sorted = await Task.detached { AssetMetadata.chronological(records) }.value
            // A newer refresh or loss of access invalidates an in-flight snapshot.
            guard current == generation else { return }
            authorization = library.authorizationStatus
            guard authorization == .authorized || authorization == .limited else {
                library.stopObserving()
                assets = []
                state = .idle
                return
            }
            if let reason = library.unavailabilityReason {
                pause(reason)
                return
            }
            assets = sorted
            state = .ready
            revision += 1
        } catch {
            guard current == generation else { return }
            pause(error.localizedDescription)
        }
    }

    public func requestAccess() async {
        guard !isRequestingAuthorization else { return }
        if library.authorizationStatus == .notDetermined {
            isRequestingAuthorization = true
            _ = await library.requestAuthorization()
            isRequestingAuthorization = false
        }
        await refresh()
    }

    public func handle(_ event: LibraryEvent) async {
        switch event {
        case .changed: await refresh()
        case .unavailable:
            pause(library.unavailabilityReason ?? "系统照片库不可用。")
        }
    }

    private func pause(_ reason: String) {
        generation += 1
        library.stopObserving()
        assets = []
        state = .unavailable(reason)
    }
}
