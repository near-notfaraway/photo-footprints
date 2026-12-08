import PhotoFootprintsCore
import SwiftUI

struct MediaViewer: View {
    let assets: [AssetMetadata]
    let orderedIDs: [String]
    let available: Bool
    let revision: Int
    let clock: BrowseClock
    let requests: any MediaRequesting
    @Binding var state: BrowsingState

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("照片与视频").font(.headline)
                Spacer()
                Button("上一条", systemImage: "chevron.left") { move(-1) }
                    .disabled(state.adjacentAssetID(by: -1, orderedIDs: orderedIDs) == nil || !available)
                Button("下一条", systemImage: "chevron.right") { move(1) }
                    .disabled(state.adjacentAssetID(by: 1, orderedIDs: orderedIDs) == nil || !available)
                Button("关闭") { state.closeViewer() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            if available, let asset = assets.first(where: { $0.id == state.selectedAssetID }) {
                MediaCanvas(asset: asset, revision: revision, requests: requests)
                    .id(asset.id)
                HStack {
                    if let date = asset.capturedAt {
                        Text(date, format: Date.FormatStyle(date: .numeric, time: .shortened,
                            locale: Locale(identifier: "zh_CN"), calendar: clock.calendar, timeZone: clock.calendar.timeZone))
                    } else { Text("日期未知") }
                    Spacer()
                    Text("\(asset.pixelWidth) × \(asset.pixelHeight)")
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                ContentUnavailableView("暂时无法访问当前资源", systemImage: "exclamationmark.triangle",
                                       description: Text("访问权限或照片库读取失败不代表资源已删除。请恢复访问后刷新，或关闭查看。"))
                Spacer()
            }
        }.padding(16).frame(width: 900, height: 650)
    }
    private func move(_ offset: Int) {
        if let id = state.adjacentAssetID(by: offset, orderedIDs: orderedIDs) { state.viewAsset(id) }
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
    let asset: AssetMetadata
    let revision: Int
    let open: () -> Void
    @Environment(\.displayScale) private var scale
    @State private var loader: MediaLoader

    init(asset: AssetMetadata, revision: Int, requests: any MediaRequesting, open: @escaping () -> Void) {
        self.asset = asset; self.revision = revision; self.open = open
        _loader = State(initialValue: MediaLoader(requests: requests))
    }
    var body: some View {
        let target = MediaTarget(assetID: asset.id, kind: asset.kind,
                                 pixelSize: CGSize(width: 72 * scale, height: 54 * scale),
                                 thumbnail: true, revision: revision)
        Group {
            if let error = loader.error {
                Button("重试") { loader.retry() }.help(error).accessibilityLabel("重试当前缩略图")
            } else {
                Button(action: open) {
                    ZStack {
                        if let image = loader.content?.image { Image(nsImage: image).resizable().scaledToFit() }
                        if loader.isLoading { ProgressView(value: loader.progress).controlSize(.small) }
                    }.frame(width: 72, height: 54)
                }.buttonStyle(.plain).accessibilityLabel("打开当前照片或视频")
            }
        }.frame(width: 72, height: 54)
            .task(id: target) { if !Task.isCancelled { loader.load(target) } }
            .onDisappear { loader.stop() }
    }
}
