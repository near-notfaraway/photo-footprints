import PhotoFootprintsCore
import SwiftUI

struct ManualTagEditor: View {
    let asset: AssetMetadata
    let detail: BrowseDetails?
    let original: ManualTag?
    let resolver: CityResolver
    let readError: ManualTagError?
    let save: (TagEdit<Day>, TagEdit<ManualCityID>) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dayEdit: TagEdit<Day> = .keep
    @State private var cityEdit: TagEdit<ManualCityID> = .keep
    @State private var search = ""
    @State private var error: String?
    private let civil = BrowseClock(timeZone: TimeZone(secondsFromGMT: 0)!)

    private var originalCityAvailable: Bool { detail?.city != nil && detail?.manualCity == false }
    private var draftDay: Day? {
        switch dayEdit {
        case .keep: original?.day
        case .set(let day): day
        case .clear: nil
        }
    }
    private var draftCity: ManualCityID? {
        switch cityEdit {
        case .keep: original?.city
        case .set(let id): id
        case .clear: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("人工补标").font(.title3.bold())
            Text("补记的信息只保存在这台 Mac。照片库的原始信息优先。")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Group {
                HStack {
                    Text("拍摄日期").font(.headline)
                    Spacer()
                    if draftDay != nil { Button("清除日期补标") { dayEdit = .clear } }
                }
                if asset.capturedAt != nil {
                    Text(original?.day == nil ? "已有原始日期" : "已恢复原始日期；可以清除旧补标。")
                } else if let day = draftDay, let date = civil.date(day) {
                    DatePicker("补记日期", selection: Binding(get: { date }, set: { dayEdit = .set(civil.day($0)) }),
                               displayedComponents: .date)
                        .environment(\.calendar, civil.calendar)
                        .environment(\.timeZone, civil.calendar.timeZone)
                } else {
                    Button("选择日期") { dayEdit = .set(BrowseClock().day(Date())) }
                }
            }
            Divider()
            HStack {
                Text("拍摄城市").font(.headline)
                Spacer()
                if draftCity != nil { Button("清除城市补标") { cityEdit = .clear; search = "" } }
            }
            if originalCityAvailable {
                Text(original?.city == nil ? "已有识别城市" : "已识别出城市；可以清除旧补标。")
            } else {
                cityPicker
            }
            if let message = readError?.errorDescription ?? error {
                Label(message, systemImage: "exclamationmark.circle").font(.callout)
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存补标") {
                    do {
                        try save(dayEdit, cityEdit)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(readError != nil || (dayEdit == .keep && cityEdit == .keep))
            }
        }
        .padding(18)
        .frame(width: 450)
        .task {
            if !originalCityAvailable { await resolver.loadManualDirectory() }
        }
    }

    @ViewBuilder private var cityPicker: some View {
        if let picked = draftCity {
            if let choice = resolver.manualDirectory[picked] {
                Text(choice.label).foregroundStyle(.secondary)
            } else if resolver.directoryUnavailable || !resolver.manualDirectory.isEmpty {
                Text("旧补标城市在当前离线目录里不可用。").foregroundStyle(.secondary)
            }
        }
        if resolver.directoryUnavailable {
            Text("离线城市目录不可用，仍可补记日期。").foregroundStyle(.secondary)
            Button("重试读取离线目录") { Task { await resolver.loadManualDirectory() } }
        } else if resolver.manualDirectory.isEmpty {
            ProgressView("正在读取离线城市目录…").controlSize(.small)
        } else {
            TextField("搜索城市", text: $search, prompt: Text("城市、地区或国家"))
                .accessibilityLabel("搜索城市")
            let matches = CityChoice.search(in: Array(resolver.manualDirectory.values), term: search)
            if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if matches.isEmpty {
                    Text("没有匹配的城市").foregroundStyle(.secondary)
                } else {
                    let labels = Dictionary(grouping: matches, by: \.label)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(matches.prefix(30)) { choice in
                                let title = labels[choice.label, default: []].count > 1
                                    ? "\(choice.label) · \(choice.city.entityID)" : choice.label
                                Button(title) {
                                    cityEdit = .set(choice.id)
                                    search = ""
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 110)
                    if matches.count > 30 { Text("仅显示前 30 项，可继续缩小搜索范围。").font(.caption) }
                }
            }
        }
    }
}
