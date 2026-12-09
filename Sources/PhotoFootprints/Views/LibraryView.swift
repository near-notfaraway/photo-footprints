import AppKit
import MapKit
import Photos
import PhotoFootprintsCore
import SwiftUI

struct LibraryView: View {
    let model: LibraryModel
    private let mediaRequests = PhotoKitMediaRequests()
    @Environment(\.scenePhase) private var scenePhase
    @State private var timeZone = TimeZone.current
    @State private var browsing = BrowsingState()
    @State private var resolver = CityResolver()
    @State private var tags = ManualTagStore()
    @State private var mapRegion: MKCoordinateRegion?
    @State private var initializedMonth = false
    @State private var descending = false
    @State private var viewerDismissal = 0
    @State private var browserSize = CGSize(width: 760, height: 540)

    var body: some View {
        let snapshot = makeSnapshot()
        VStack(alignment: .leading, spacing: 0) {
            content(snapshot)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.authorization != .notDetermined {
                    Button("刷新", systemImage: "arrow.clockwise") {
                        Task { await model.refresh() }
                    }
                    .disabled(model.state == .loading || model.isRequestingAuthorization)
                }
            }
        }
        .task {
            if tags.entries.values.contains(where: { $0.city != nil }) {
                await resolver.loadManualDirectory()
            }
            await model.refresh()
            updateRecognition()
        }
        .onChange(of: model.assets) { _, assets in
            resolver.update(assets)
            if !initializedMonth, let day = makeSnapshot().details.values.compactMap(\.day).max() {
                browsing.browse(YearMonth(day.year, day.month))
                initializedMonth = true
            }
            reconcileSelection()
        }
        .onChange(of: model.state) { _, _ in
            updateRecognition()
            reconcileSelection()
        }
        .onChange(of: model.revision) { _, _ in reconcileSelection() }
        .onChange(of: resolver.places) { _, _ in reconcileSelection() }
        .onChange(of: tags.entries) { _, _ in reconcileSelection() }
        .onChange(of: resolver.manualDirectory.isEmpty) { _, _ in reconcileSelection() }
        .onChange(of: scenePhase) { _, phase in
            updateRecognition()
            // PhotoKit has an unavailable callback, but no became-available callback.
            if phase == .active { Task { await model.refresh() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            timeZone = .current
            browsing.clearStop()
        }
        .onDisappear {
            resolver.setForeground(false)
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { browserSize = $0 }
        .sheet(isPresented: Binding(get: { browsing.selectedAssetID != nil },
                                    set: { if !$0 { browsing.closeViewer() } }),
               onDismiss: { viewerDismissal += 1 }) {
            let ordered = descending ? Array(snapshot.visibleAssets.reversed()) : snapshot.visibleAssets
            MediaViewer(assets: model.assets, orderedIDs: ordered.map(\.id), details: snapshot.details,
                        available: (model.authorization == .authorized || model.authorization == .limited)
                            && (model.state == .ready || model.state == .loading),
                        revision: model.revision, clock: BrowseClock(timeZone: timeZone),
                        requests: mediaRequests, resolver: resolver, tags: tags, saveTags: saveTags,
                        state: $browsing)
                .frame(width: min(920, max(520, browserSize.width - 48)),
                       height: min(650, max(360, browserSize.height - 72)))
        }
    }

    @ViewBuilder private func content(_ snapshot: BrowseSnapshot) -> some View {
        switch model.authorization {
        case .notDetermined:
            VStack(alignment: .leading, spacing: 12) {
                Text("访问照片库").font(.title3)
                Text("授权后可只读浏览「照片」中的照片、实况照片和视频。媒体按查看需要加载，iCloud 资源可能需要下载；不会修改原照片。")
                Button("访问照片库") { Task { await model.requestAccess() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isRequestingAuthorization)
                if model.isRequestingAuthorization {
                    ProgressView("等待系统授权…")
                }
            }.padding(24)
        case .denied:
            Text("照片库访问已被拒绝。请在「系统设置 > 隐私与安全性 > 照片」中允许 Photo Footprints 访问，然后返回或刷新。")
            settingsButton
        case .restricted:
            Text("系统限制了照片库访问。请检查家长控制或设备管理限制，应用无法解除这些限制。")
        case .authorized, .limited:
            if model.authorization == .limited {
                Text("当前仅显示系统有限授权允许访问的资源。")
                    .foregroundStyle(.secondary)
            }
            switch model.state {
            case .idle:
                ProgressView("正在读取照片信息…")
            case .unavailable(let reason):
                Text("无法读取系统照片库。").font(.headline)
                Text(reason).foregroundStyle(.secondary).textSelection(.enabled)
                Text("请打开「照片」，检查系统照片库和 iCloud 同步状态。照片库可用后返回或点击「刷新」。")
            case .loading, .ready:
                if model.assets.isEmpty {
                    if model.state == .loading {
                        ProgressView("正在读取照片信息…")
                    } else {
                        ContentUnavailableView("没有可访问的照片或视频", systemImage: "photo.on.rectangle",
                                               description: Text("列表不包含隐藏资源。请在「照片」中检查系统照片库和 iCloud 同步，然后刷新。"))
                    }
                } else {
                    BrowserView(result: snapshot, assetCount: model.assets.count, resolver: resolver,
                                clock: BrowseClock(timeZone: timeZone),
                                state: $browsing, mapRegion: $mapRegion, descending: $descending,
                                mediaRequests: mediaRequests, revision: model.revision,
                                viewerDismissal: viewerDismissal)
                    if model.state == .loading {
                        Text("正在刷新拍摄信息，保留当前选择。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        @unknown default:
            Text("系统返回了不支持的照片授权状态，未读取照片。")
        }
    }

    private var settingsButton: some View {
        Button("打开隐私设置") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func updateRecognition() {
        resolver.update(model.assets)
        resolver.setForeground(scenePhase == .active && model.state == .ready)
    }
    private func reconcileSelection() {
        // A read error or revoked authorization is not proof that selected resources were deleted.
        guard model.state == .ready else { return }
        browsing.reconcileViewer(assetIDs: model.assets.map(\.id), libraryReady: true)
        browsing.reconcile(with: makeSnapshot())
    }

    private func makeSnapshot() -> BrowseSnapshot {
        BrowseSnapshot(assets: model.assets, places: resolver.places,
                       state: browsing, clock: BrowseClock(timeZone: timeZone),
                       tags: tags.entries, directory: resolver.manualDirectory)
    }

    private func saveTags(_ id: String, _ day: TagEdit<Day>, _ city: TagEdit<ManualCityID>) throws {
        guard browsing.selectedAssetID == id,
              model.authorization == .authorized || model.authorization == .limited,
              model.state == .ready, let asset = model.assets.first(where: { $0.id == id }) else {
            throw ManualTagError.assetUnavailable
        }
        try tags.save(asset: asset, recognizedCity: asset.coordinate.flatMap { resolver.places[$0] },
                      directory: resolver.manualDirectory, day: day, city: city)
    }
}
