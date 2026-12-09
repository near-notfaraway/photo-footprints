import MapKit
import PhotoFootprintsCore
import SwiftUI

struct BrowserView: View {
    let result: BrowseSnapshot
    let assetCount: Int
    let resolver: CityResolver
    let clock: BrowseClock
    @Binding var state: BrowsingState
    @Binding var mapRegion: MKCoordinateRegion?
    @State private var fitToken = 0
    @State private var placesVisible = true
    @State private var placesPopover = false
    @State private var datePopover = false
    @State private var recognitionPopover = false
    @State private var countryOverrides: [String: Bool] = [:]
    @State private var selectedPhoto: String?
    @FocusState private var photoListFocused: Bool
    @Binding var descending: Bool
    let mediaRequests: any MediaRequesting
    let revision: Int
    var viewerDismissal = 0
    private let accent = Color.accentColor

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 980
            VStack(spacing: 0) {
                filterBar(compact: compact)
                Divider()
                NavigationSplitView(columnVisibility: Binding(
                    get: { compact || !placesVisible ? .detailOnly : .all },
                    set: { if !compact { placesVisible = $0 != .detailOnly } }
                )) {
                    sidebar(result)
                        .navigationSplitViewColumnWidth(min: 170, ideal: 220, max: 300)
                } detail: {
                    HSplitView {
                        mapPane.frame(minWidth: 405, maxWidth: .infinity, maxHeight: .infinity)
                        inspector(result).frame(minWidth: 235, idealWidth: 300, maxWidth: 370)
                    }
                }
                .toolbar(removing: .sidebarToggle)
            }
            .onChange(of: compact) { _, _ in placesPopover = false }
        }
        .onChange(of: state.timeSelection) { _, _ in fitToken += 1 }
        .onChange(of: state.selectedCityID) { _, city in
            if let city { countryOverrides[city.countryCode] = true }
        }
    }

    private func filterBar(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button("地点", systemImage: "sidebar.left") {
                    if compact { placesPopover.toggle() } else { placesVisible.toggle() }
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .accessibilityValue((compact ? placesPopover : placesVisible) ? "已展开" : "已收起")
                .popover(isPresented: $placesPopover, arrowEdge: .bottom) {
                    sidebar(result).frame(width: 260, height: 380)
                }
                Button("日期", systemImage: "calendar") { datePopover.toggle() }
                    .accessibilityValue(dateLabel)
                    .popover(isPresented: $datePopover, arrowEdge: .bottom) {
                        TimeWheelView(state: $state, snapshot: result, clock: clock).frame(width: 530)
                    }
                Button(state.routeVisible ? "隐藏足迹" : "显示足迹",
                       systemImage: "point.topleft.down.to.point.bottomright.curvepath") { state.toggleRoute() }
                    .disabled(!hasCompletedRange || state.unknownLocation)
                if !hasCompletedRange || state.unknownLocation {
                    Text(state.unknownLocation ? "地点未知时无法显示足迹" : "选定日期范围后可看足迹")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if state.timeSelection != .all || state.selectedCityID != nil || state.unknownLocation {
                    Button("清除全部") { state.clearAll() }
                }
            }
            HStack(spacing: 8) {
                if state.timeSelection != .all {
                    Button { state.clearTime() } label: { Label(dateLabel, systemImage: "xmark.circle") }
                        .accessibilityLabel("清除日期：\(dateLabel)")
                }
                if let city = state.selectedCityID {
                    Button { state.clearCity() } label: { Label(city.locality, systemImage: "xmark.circle") }
                        .accessibilityLabel("清除城市：\(city.locality)")
                }
                if state.unknownLocation {
                    Button { state.clearCity() } label: { Label("地点未知", systemImage: "xmark.circle") }
                        .accessibilityLabel("清除地点未知筛选")
                }
                if let stop = state.selectedStop {
                    Button { state.clearStop() } label: {
                        Label("第 \(stop.number) 站 · \(stop.cityID.locality)", systemImage: "xmark.circle")
                    }.accessibilityLabel("清除第 \(stop.number) 站，恢复城市和时间")
                }
                if state.rangeDraftStart != nil {
                    Text(state.rangeError ?? "暂显示当天，请选择结束日期")
                        .foregroundStyle(state.rangeError == nil ? Color.secondary : .red)
                }
            }.font(.caption).lineLimit(1)
        }.padding(10)
    }

    private var dateLabel: String {
        switch state.timeSelection {
        case .all: "任意日期"
        case .unknown: "日期未知"
        case let .range(start, end): start == end ? start.label : "\(start.label) 至 \(end.label)"
        }
    }

    private var mapPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("拍摄地图").font(.headline)
                    Text(state.timeSelection == .all ? "全部记录中的 \(result.mapCities.count) 个城市"
                         : "此时段 \(result.mapCities.count) 个城市")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("城市识别详情", systemImage: "info.circle") { recognitionPopover.toggle() }
                    .labelStyle(.iconOnly).help("城市识别详情")
                    .popover(isPresented: $recognitionPopover, arrowEdge: .bottom) { recognitionDetails }
                Button("适合视野", systemImage: "arrow.up.left.and.arrow.down.right") { fitToken += 1 }
                    .disabled(result.mapCities.isEmpty)
                    .help("缩放到当前地图上的全部地点")
            }.padding(10)
            ZStack {
                CityMapView(cities: result.mapCities, stops: result.stops,
                            selectedCity: state.selectedStop?.cityID ?? state.selectedCityID,
                            fitToken: fitToken,
                            region: $mapRegion,
                            selectCity: { city in state.selectCity(city) },
                            selectStop: { stop in state.selectStop(stop) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if result.mapCities.isEmpty {
                    VStack(spacing: 8) {
                        Text("地图暂无城市").font(.headline)
                        Text(resolver.isWorking ? "正在识别城市，可以继续浏览照片。"
                             : "当前日期没有已识别城市，仍可浏览拍摄记录。")
                            .font(.caption).foregroundStyle(.secondary)
                        if state.timeSelection != .all {
                            Button("调整日期") { datePopover = true }
                        }
                    }.padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            if resolver.pauseReason != nil || (resolver.isWorking && !result.mapCities.isEmpty) {
                Text(resolver.pauseReason != nil ? "城市识别暂不可用，仍可按时间浏览。" : "正在识别城市…")
                    .font(.caption).foregroundStyle(.secondary).padding(6)
            }
            if state.routeVisible { routeStrip(result) }
        }
    }

    private var hasCompletedRange: Bool {
        if case .range = state.timeSelection { return state.rangeDraftStart == nil }
        return false
    }
    private func sidebar(_ result: BrowseSnapshot) -> some View {
        let countries = Dictionary(grouping: result.allCities, by: \.cityID.countryCode)
        let counts = Dictionary(uniqueKeysWithValues: result.mapCities.map { ($0.id, $0.count) })
        let orderedCountries = countries.keys.sorted {
            (countryName($0), $0) < (countryName($1), $1)
        }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text("照片库").font(.caption).foregroundStyle(.secondary)
                placeRow("全部记录", count: assetCount,
                         selected: state.timeSelection == .all && state.selectedCityID == nil && !state.unknownLocation) {
                    state.clearAll()
                }
                placeRow("日期未知", count: result.unknownCount(for: nil), selected: state.timeSelection == .unknown) {
                    state.selectTime(.unknown)
                }
                placeRow("地点未知", count: result.unknownLocationCount, selected: state.unknownLocation) {
                    state.selectUnknownLocation()
                }
                Divider()
                Text("拍摄城市").font(.caption).foregroundStyle(.secondary)
                if result.allCities.isEmpty {
                    Text("尚无已识别城市").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(orderedCountries, id: \.self) { code in
                    DisclosureGroup(isExpanded: Binding(
                        get: { countryOverrides[code] ?? (code == orderedCountries.first) },
                        set: { countryOverrides[code] = $0 }
                    )) {
                        ForEach(countries[code] ?? []) { city in
                            placeRow(city.cityID.locality, count: counts[city.id, default: 0],
                                     selected: state.selectedCityID == city.id,
                                     subtitle: city.id.administrativeArea) {
                                state.selectCity(state.selectedCityID == city.id ? nil : city.id)
                            }
                        }
                    } label: {
                        Text(countryName(code)).font(.subheadline.weight(.medium))
                    }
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
            }.padding(14)
        }.buttonStyle(.plain)
    }

    private func placeRow(_ title: String, count: Int, selected: Bool,
                          subtitle: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(selected ? .semibold : .regular)
                    if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.caption2).foregroundStyle(.secondary) }
                }
                Spacer()
                Text("\(count)").font(.caption).foregroundStyle(.secondary)
            }
            .padding(6)
            .background(selected ? accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .accessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: "，"))
        .accessibilityValue("\(selected ? "已选择，" : "")\(count) 条记录")
    }

    private func countryName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    private var recognitionDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("城市识别详情").font(.headline)
            Text(recognitionStatus).foregroundStyle(.secondary)
            Text("已识别 \(resolver.progress.recognized) / \(resolver.progress.located) 条有坐标记录")
            Text("\(resolver.progress.uniqueCoordinates) 个精确坐标 · 未识别 \(resolver.progress.unresolved) 条")
            if let city = state.selectedCityID { Text("当前城市地区：\(city.regionLabel)").foregroundStyle(.secondary) }
            if let warning = resolver.cacheWarning { Text(warning).foregroundStyle(.secondary) }
            if resolver.isWorking { ProgressView().controlSize(.small) }
            if resolver.progress.unresolved > 0 {
                Button("重试未识别城市") { resolver.retry() }
                    .disabled(resolver.isWorking || !resolver.foreground)
            }
        }.font(.callout).padding(16).frame(width: 300, alignment: .leading)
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
            Text("箭头表示拍摄顺序，不代表实际走过的路线。").font(.caption2).foregroundStyle(.secondary)
            if result.stops.isEmpty {
                Text("没有可绘制的已识别拍摄点。").font(.caption)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(result.stops) { stop in
                            Button { state.selectStop(stop) } label: {
                                Label("\(stop.number)  \(stop.cityID.locality) · \(stop.assetIDs.count) 条",
                                      systemImage: state.selectedStop?.number == stop.number ? "checkmark.circle.fill" : "circle")
                                    .font(.caption).padding(4)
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
        let ordered = descending ? Array(result.visibleAssets.reversed()) : result.visibleAssets
        let orderedIDs = ordered.map(\.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("照片与视频").font(.headline)
                Spacer()
                Text("当前 \(result.visibleAssets.count) 项").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 14).padding(.top, 16)
            Picker("拍摄排序", selection: $descending) {
                Text("由早到晚").tag(false)
                Text("由晚到早").tag(true)
            }.padding(.horizontal, 14).accessibilityLabel("拍摄记录排序")
            if ordered.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("没有符合当前筛选的照片或视频").font(.callout)
                        .focusable().focused($photoListFocused)
                    if state.selectedCityID != nil { Button("清除城市") { state.clearCity() } }
                    if state.unknownLocation { Button("清除地点未知") { state.clearCity() } }
                    if state.timeSelection != .all { Button("调整日期") { datePopover = true } }
                }.padding(14)
                Spacer()
            } else {
                ScrollViewReader { scroll in
                    List(ordered, selection: $selectedPhoto) { asset in
                        photoRow(asset, detail: result.details[asset.id])
                            .tag(asset.id)
                            .onTapGesture { openPhoto(asset.id, orderedIDs: orderedIDs) }
                            .accessibilityAction { openPhoto(asset.id, orderedIDs: orderedIDs) }
                    }
                    .listStyle(.plain)
                    .focused($photoListFocused)
                    .accessibilityLabel("照片和视频列表")
                    .onKeyPress(.return) {
                        guard let selectedPhoto, orderedIDs.contains(selectedPhoto) else { return .ignored }
                        openPhoto(selectedPhoto, orderedIDs: orderedIDs)
                        return .handled
                    }
                    .onChange(of: viewerDismissal) { _, _ in
                        let restored = state.takeViewerReturnID(orderedIDs: orderedIDs)
                        if let restored, restored != selectedPhoto { scroll.scrollTo(restored) }
                        selectedPhoto = restored
                        photoListFocused = true
                    }
                }
            }
        }.frame(maxHeight: .infinity)
            .onChange(of: viewerDismissal) { _, _ in
                if ordered.isEmpty {
                    _ = state.takeViewerReturnID(orderedIDs: [])
                    selectedPhoto = nil
                    photoListFocused = true
                }
            }
    }

    private func openPhoto(_ id: String, orderedIDs: [String]) {
        selectedPhoto = id
        state.viewAsset(id, orderedIDs: orderedIDs)
    }

    private func photoRow(_ asset: AssetMetadata, detail: BrowseDetails?) -> some View {
        let title = asset.kind == .livePhoto ? "实况照片" : asset.kind == .video ? "视频" : "照片"
        return HStack(spacing: 10) {
            AssetThumbnail(asset: asset, revision: revision, requests: mediaRequests)
            VStack(alignment: .leading, spacing: 5) {
                if let date = asset.capturedAt {
                    Text(date, format: Date.FormatStyle(date: .numeric, time: .shortened,
                        locale: Locale(identifier: "zh_CN"), calendar: clock.calendar, timeZone: clock.calendar.timeZone))
                        .font(.subheadline.weight(.medium))
                } else if let day = detail?.day {
                    Text("\(day.year.formatted(.number.grouping(.never)))/\(day.month)/\(day.day) · 人工补标")
                        .font(.subheadline.weight(.medium))
                } else { Text("日期未知").font(.subheadline.weight(.medium)) }
                Text(detail?.city.map { city in
                    detail?.manualCity == true ? "\(city.locality) · 人工补标" : city.locality
                }
                     ?? (asset.coordinate == nil ? "无有效位置" : "城市未识别"))
                    .font(.caption).foregroundStyle(.secondary)
                if asset.kind == .livePhoto {
                    Label("实况照片", systemImage: "livephoto").font(.caption)
                } else if asset.kind == .video {
                    Label(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)),
                          systemImage: "play.rectangle").font(.caption)
                }
            }.lineLimit(2)
            Spacer(minLength: 0)
            if asset.id == selectedPhoto {
                Image(systemName: "checkmark.circle").font(.caption).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(asset.id == selectedPhoto ? "已选择，\(title)" : title)
        .accessibilityHint("打开\(title)")
    }
}
