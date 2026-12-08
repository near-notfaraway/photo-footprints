import MapKit
import PhotoFootprintsCore
import SwiftUI

struct BrowserView: View {
    let assets: [AssetMetadata]
    let resolver: CityResolver
    let clock: BrowseClock
    @Binding var state: BrowsingState
    @Binding var mapRegion: MKCoordinateRegion?
    @State private var fitToken = 0
    @Binding var descending: Bool
    let mediaRequests: any MediaRequesting
    let revision: Int
    private let accent = Color(red: 0.14, green: 0.42, blue: 0.32)
    private var snapshot: BrowseSnapshot {
        BrowseSnapshot(assets: assets, places: resolver.places, state: state, clock: clock)
    }

    var body: some View {
        let result = snapshot
        HStack(alignment: .top, spacing: 0) {
            sidebar(result).frame(width: 205)
            Divider()
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.selectedStop.map { "第 \($0.number) 站 · \($0.cityID.locality)" }
                             ?? state.selectedCityID.map { "\($0.locality)的拍摄记录" }
                             ?? "拍过照片的城市").font(.title3.weight(.semibold))
                        Text("\(result.mapCities.count) 个城市 · \(result.visibleAssets.count) 条当前记录")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(state.routeVisible ? "隐藏足迹" : "显示足迹") { state.toggleRoute() }
                        .accessibilityLabel("切换时间范围足迹")
                        .accessibilityValue(state.routeVisible ? "足迹已显示" : "足迹已隐藏")
                        .disabled(!hasCompletedRange)
                }.padding(10)
                HStack(spacing: 8) {
                    if let city = state.selectedCityID {
                        Button("\(city.locality) ×") { state.clearCity() }
                            .accessibilityLabel("清除城市选择")
                    }
                    if let stop = state.selectedStop {
                        Button("第 \(stop.number) 站 ×") { state.clearStop() }
                            .accessibilityLabel("清除足迹节点选择，恢复城市和时间")
                    }
                    Spacer()
                    Button("适合视野", systemImage: "arrow.up.left.and.arrow.down.right") { fitToken += 1 }
                        .accessibilityLabel("显示全部当前时间城市")
                }
                .font(.caption).buttonStyle(.bordered).padding(.horizontal, 12).padding(.bottom, 8)
                CityMapView(cities: result.mapCities, stops: result.stops,
                            selectedCity: state.selectedStop?.cityID ?? state.selectedCityID,
                            fitToken: fitToken,
                            region: $mapRegion,
                            selectCity: { city in state.selectCity(city) },
                            selectStop: { stop in state.selectStop(stop) })
                    .frame(minHeight: 150, maxHeight: .infinity)
                if result.mapCities.isEmpty {
                    Text("当前时间没有已识别城市。无位置或待识别记录仍可在右侧浏览。")
                        .font(.caption).foregroundStyle(.secondary).padding(8)
                }
                if state.routeVisible {
                    routeStrip(result)
                }
                Divider()
                TimeWheelView(state: $state, snapshot: result, clock: clock)
            }.frame(minWidth: 450, maxWidth: .infinity)
            Divider()
            inspector(result).frame(width: 290)
        }
        .tint(accent)
        .onChange(of: state.timeSelection) { _, _ in fitToken += 1 }
    }

    private var hasCompletedRange: Bool {
        if case .range = state.timeSelection { return state.rangeDraftStart == nil }
        return false
    }
    private func sidebar(_ result: BrowseSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("照片库").font(.caption).foregroundStyle(.secondary)
                Button { state.clearAll() } label: {
                    HStack { Text("全部记录"); Spacer(); Text("\(assets.count)").foregroundStyle(.secondary) }
                }.accessibilityLabel("全部记录，清除城市和时间")
                Button { state.selectTime(.unknown) } label: {
                    HStack { Text("日期未知"); Spacer(); Text("\(result.unknownCount(for: nil))").foregroundStyle(.secondary) }
                }.accessibilityLabel("全库日期未知，清除城市选择")
                Divider()
                Text("拍摄城市").font(.caption).foregroundStyle(.secondary)
                if result.allCities.isEmpty {
                    Text("尚无已识别城市").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(result.allCities) { city in
                    Button { state.selectCity(state.selectedCityID == city.cityID ? nil : city.cityID) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(city.cityID.locality).fontWeight(state.selectedCityID == city.cityID ? .semibold : .regular)
                                Spacer()
                                Text("\(result.mapCities.first { $0.cityID == city.cityID }?.count ?? 0)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(city.cityID.regionLabel).font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(state.selectedCityID == city.cityID ? accent.opacity(0.1) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityLabel("城市列表 \(city.cityID.locality)，\(city.cityID.regionLabel)")
                    .accessibilityValue(state.selectedCityID == city.cityID ? "已选择" : "未选择")
                }
                Divider()
                Text("到访时间段").font(.subheadline.weight(.semibold))
                if let city = state.selectedCityID {
                    Text("按完整城市拍摄日期分组，空一天另起一段。")
                        .font(.caption2).foregroundStyle(.secondary)
                    ForEach(result.visits(for: city)) { visit in
                        Button {
                            state.selectTime(.range(visit.start, visit.end))
                            state.browse(YearMonth(visit.start.year, visit.start.month))
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(visit.start == visit.end ? visit.start.label : "\(visit.start.label) 至 \(visit.end.label)")
                                    .font(.caption)
                                Text("\(visit.count) 条记录").font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 5)
                        }
                        .accessibilityLabel("城市到访 \(city.locality)，\(visit.start.label) 至 \(visit.end.label)，\(visit.count) 条记录")
                    }
                    Text("该城市日期未知：\(result.unknownCount(for: city)) 条")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("选择城市，回看不同时间的记录。").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text("城市识别").font(.subheadline.weight(.semibold))
                Text("已识别 \(resolver.progress.recognized) / \(resolver.progress.located) 条有坐标记录")
                    .font(.caption).accessibilityLabel("城市识别覆盖")
                Text("\(resolver.progress.uniqueCoordinates) 个精确坐标 · 待识别 \(resolver.progress.unresolved) 条")
                    .font(.caption2).foregroundStyle(.secondary)
                if resolver.isWorking { ProgressView().controlSize(.small) }
                Text(recognitionStatus).font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel("城市识别状态").accessibilityValue(recognitionStatus)
                if let warning = resolver.cacheWarning { Text(warning).font(.caption2).foregroundStyle(.secondary) }
                Button("重试未识别城市") { resolver.retry() }
                    .font(.caption).accessibilityLabel("重试未识别城市")
                    .disabled(resolver.isWorking || !resolver.foreground || resolver.progress.unresolved == 0)
            }.padding(14)
        }.buttonStyle(.plain)
    }

    private var recognitionStatus: String {
        if !resolver.foreground { return "应用不在前台，识别已暂停。" }
        if resolver.pauseReason != nil { return "城市边界包无法读取，城市识别不可用；照片与时间浏览仍可使用。重新打开或重试可再次加载。" }
        if resolver.isWorking { return "正在本机查询离线城市边界，时间浏览可继续使用。" }
        if resolver.progress.unresolved > 0 { return "部分坐标未覆盖或归属有歧义，仍可按时间浏览。" }
        return "当前有坐标记录已识别。无有效坐标的记录不加入地图。"
    }
    private func routeStrip(_ result: BrowseSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("按时间连接城市代表点，直线不表示实际道路。").font(.caption2).foregroundStyle(.secondary)
            if result.stops.isEmpty {
                Text("没有可绘制的已识别拍摄点。").font(.caption)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(result.stops) { stop in
                            Button { state.selectStop(stop) } label: {
                                Text("\(stop.number)  \(stop.cityID.locality) · \(stop.assetIDs.count) 条")
                                    .font(.caption).padding(7)
                                    .background(state.selectedStop?.number == stop.number ? accent.opacity(0.15) : accent.opacity(0.05),
                                                in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("足迹第 \(stop.number) 站 \(stop.cityID.locality)，\(stop.cityID.regionLabel)，\(stop.assetIDs.count) 条记录")
                            .accessibilityValue(state.selectedStop?.number == stop.number ? "当前节点" : "选择本次停留")
                        }
                    }
                }
            }
        }.padding(8)
    }
    private func inspector(_ result: BrowseSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("照片与视频").font(.headline)
                Spacer()
                Text("\(result.visibleAssets.count) 条").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 14).padding(.top, 16)
            Picker("拍摄排序", selection: $descending) {
                Text("由早到晚").tag(false)
                Text("由晚到早").tag(true)
            }.padding(.horizontal, 14).accessibilityLabel("拍摄记录排序")
            if result.visibleAssets.isEmpty {
                Text("没有符合选择的记录。\n可以清除城市或调整时间。")
                    .font(.callout).foregroundStyle(.secondary).padding(14)
                Spacer()
            } else {
                List(descending ? Array(result.visibleAssets.reversed()) : result.visibleAssets) { asset in
                    HStack(alignment: .top, spacing: 8) {
                        AssetThumbnail(asset: asset, revision: revision, requests: mediaRequests) { state.viewAsset(asset.id) }
                        Button { state.viewAsset(asset.id) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Image(systemName: kindIcon(asset.kind)).foregroundStyle(accent)
                                    Text(kindLabel(asset.kind)).font(.subheadline.weight(.medium))
                                }
                                if let date = asset.capturedAt {
                                    Text(date, format: Date.FormatStyle(date: .numeric, time: .shortened,
                                        locale: Locale(identifier: "zh_CN"), calendar: clock.calendar, timeZone: clock.calendar.timeZone))
                                        .font(.caption)
                                } else { Text("日期未知").font(.caption) }
                                Text(asset.coordinate.flatMap { resolver.places[$0]?.locality }
                                     ?? (asset.coordinate == nil ? "无有效位置" : "城市未识别"))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text("\(asset.pixelWidth) × \(asset.pixelHeight)" +
                                     (asset.kind == .video ? " · \(Int(asset.duration)) 秒" : ""))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 6).accessibilityElement(children: .combine)
                        }.buttonStyle(.plain).accessibilityLabel("查看\(kindLabel(asset.kind))")
                    }
                }.listStyle(.plain)
            }
            Text("点击查看内容。媒体按需加载，关闭后保留城市与时间选择。")
                .font(.caption2).foregroundStyle(.secondary).padding(14)
        }.frame(maxHeight: .infinity)
    }
    private func kindIcon(_ kind: MediaKind) -> String {
        switch kind { case .photo: "photo"; case .livePhoto: "livephoto"; case .video: "video" }
    }
    private func kindLabel(_ kind: MediaKind) -> String {
        switch kind { case .photo: "照片"; case .livePhoto: "实况照片"; case .video: "视频" }
    }
}
