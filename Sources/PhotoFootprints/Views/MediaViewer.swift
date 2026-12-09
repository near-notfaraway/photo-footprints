import PhotoFootprintsCore
import SwiftUI

struct MediaViewer: View {
    let assets: [AssetMetadata]
    let orderedIDs: [String]
    let details: [String: BrowseDetails]
    let available: Bool
    let revision: Int
    let clock: BrowseClock
    let requests: any MediaRequesting
    let resolver: CityResolver
    let tags: ManualTagStore
    let saveTags: (String, TagEdit<Day>, TagEdit<ManualCityID>) throws -> Void
    @Binding var state: BrowsingState
    @FocusState private var navigationFocused: Bool
    @State private var editing = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("照片与视频").font(.headline)
                    if let id = state.selectedAssetID {
                        if let index = orderedIDs.firstIndex(of: id) {
                            Text("第 \(index + 1) 项，共 \(orderedIDs.count) 项")
                        } else { Text("当前项目已离开筛选结果") }
                    }
                }
                .font(.caption).accessibilityElement(children: .combine)
                .accessibilityHint("使用左右方向键浏览相邻项目")
                .focusable().focused($navigationFocused)
                .focusEffectDisabled()
                .onKeyPress(.leftArrow) { move(-1) }
                .onKeyPress(.rightArrow) { move(1) }
                Spacer()
                Button("上一项", systemImage: "chevron.left") { _ = move(-1) }
                    .disabled(state.adjacentAssetID(by: -1, orderedIDs: orderedIDs) == nil || !available)
                Button("下一项", systemImage: "chevron.right") { _ = move(1) }
                    .disabled(state.adjacentAssetID(by: 1, orderedIDs: orderedIDs) == nil || !available)
                Button("关闭") { state.closeViewer() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if available, let asset = assets.first(where: { $0.id == state.selectedAssetID }) {
                let detail = details[asset.id]
                let tag = tags.entries[asset.id]
                MediaCanvas(asset: asset, revision: revision, requests: requests)
                    .id(asset.id)
                HStack {
                    if let date = asset.capturedAt {
                        Text(date, format: Date.FormatStyle(date: .numeric, time: .shortened,
                            locale: Locale(identifier: "zh_CN"), calendar: clock.calendar, timeZone: clock.calendar.timeZone))
                    } else if let day = detail?.day {
                        Text("\(day.year.formatted(.number.grouping(.never)))/\(day.month)/\(day.day) · 人工补标")
                    } else { Text("日期未知") }
                    if let city = detail?.city {
                        Text(detail?.manualCity == true ? "\(city.locality) · 人工补标" : city.locality)
                    } else {
                        Text("地点未知")
                    }
                    Spacer()
                    Text("\(asset.pixelWidth) × \(asset.pixelHeight) 像素").foregroundStyle(.secondary)
                    if asset.capturedAt == nil || detail?.city == nil || tag != nil || detail?.manualCity == true {
                        Button(tag == nil ? "补标" : "编辑补标") { editing = true }
                            .accessibilityHint("在本机补记拍摄日期或城市")
                    }
                }.font(.caption).foregroundStyle(.secondary)
                    .sheet(isPresented: $editing) {
                        ManualTagEditor(asset: asset, detail: detail, original: tag, resolver: resolver,
                                        readError: tags.readError) { day, city in
                            try saveTags(asset.id, day, city)
                        }.id(asset.id)
                    }
            } else {
                ContentUnavailableView("暂时无法访问当前资源", systemImage: "exclamationmark.triangle",
                                       description: Text("访问权限或照片库读取失败不代表资源已删除。请恢复访问后刷新，或关闭查看。"))
                Spacer()
            }
        }.padding(16)
            .defaultFocus($navigationFocused, true)
    }
    private func move(_ offset: Int) -> KeyPress.Result {
        guard !editing, available, let id = state.adjacentAssetID(by: offset, orderedIDs: orderedIDs) else { return .ignored }
        state.viewAsset(id)
        return .handled
    }
}

private struct MediaCanvas: View {
    let asset: AssetMetadata
    let revision: Int
    @Environment(\.displayScale) private var scale
    @State private var loader: MediaLoader
    @State private var livePlaying = false
    @State private var muted = false
    @State private var playbackError: String?

    init(asset: AssetMetadata, revision: Int, requests: any MediaRequesting) {
        self.asset = asset; self.revision = revision
        _loader = State(initialValue: MediaLoader(requests: requests))
    }
    var body: some View {
        GeometryReader { geometry in
            let target = MediaTarget(assetID: asset.id, kind: asset.kind,
                                     pixelSize: CGSize(width: geometry.size.width * scale, height: geometry.size.height * scale),
                                     thumbnail: false, revision: revision)
            VStack(spacing: 8) {
                ZStack {
                    if playbackError == nil {
                        switch loader.content {
                        case .image(let image):
                            Image(nsImage: image).resizable().scaledToFit()
                                .accessibilityLabel("当前照片")
                        case .livePhoto(let photo):
                            LivePhotoNativeView(photo: photo, playback: livePlaying, muted: muted,
                                                began: { livePlaying = true }, ended: { livePlaying = false })
                                .accessibilityLabel("实况照片原生播放区域")
                        case .video(let item):
                            VideoNativeView(item: item, failure: { playbackError = $0 })
                                .accessibilityLabel("视频系统播放器")
                        case nil:
                            Color.clear
                        }
                    }
                    if loader.isLoading {
                        VStack {
                            ProgressView(value: loader.progress)
                            Text("正在加载，可按需从 iCloud 下载…").font(.caption)
                        }.padding(12).frame(width: 260).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }
                    if let error = playbackError ?? loader.error {
                        VStack(spacing: 10) {
                            Text("当前资源加载失败").font(.headline)
                            Text(error).font(.caption).textSelection(.enabled)
                            Button("重试当前资源") {
                                playbackError = nil
                                loader.load(target)
                            }
                        }.padding(16).frame(maxWidth: 420).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if asset.kind == .livePhoto {
                    HStack {
                        Button("播放实况", systemImage: "livephoto.play") { livePlaying = true }
                            .disabled(loader.content == nil || livePlaying || loader.error != nil)
                        Button("停止", systemImage: "stop.fill") { livePlaying = false }.disabled(!livePlaying)
                        Toggle("声音", isOn: Binding(get: { !muted }, set: { muted = !$0 }))
                    }
                }
            }
            .task(id: target) {
                guard !Task.isCancelled else { return }
                livePlaying = false
                playbackError = nil
                loader.load(target)
            }
        }
        .onDisappear { loader.stop(); livePlaying = false }
    }
}

struct AssetThumbnail: View {
    private static let size = CGSize(width: 120, height: 90)
    let asset: AssetMetadata
    let revision: Int
    @Environment(\.displayScale) private var scale
    @State private var loader: MediaLoader

    init(asset: AssetMetadata, revision: Int, requests: any MediaRequesting) {
        self.asset = asset; self.revision = revision
        _loader = State(initialValue: MediaLoader(requests: requests))
    }
    var body: some View {
        let target = MediaTarget(assetID: asset.id, kind: asset.kind,
                                 pixelSize: CGSize(width: Self.size.width * scale, height: Self.size.height * scale),
                                 thumbnail: true, revision: revision)
        ZStack {
            Rectangle().fill(.quaternary)
            if let image = loader.content?.image {
                Image(nsImage: image).resizable().scaledToFill()
            } else if loader.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: loader.error == nil ? "photo" : "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(.rect(cornerRadius: 5))
            .accessibilityHidden(true)
            .contextMenu {
                if loader.error != nil { Button("重试缩略图") { loader.retry() } }
            }
            .task(id: target) { if !Task.isCancelled { loader.load(target) } }
            .onDisappear { loader.stop() }
    }
}
