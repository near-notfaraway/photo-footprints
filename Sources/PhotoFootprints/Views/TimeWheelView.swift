import PhotoFootprintsCore
import SwiftUI

struct TimeWheelView: View {
    @Binding var state: BrowsingState
    let snapshot: BrowseSnapshot
    let clock: BrowseClock
    private let accent = Color(red: 0.14, green: 0.42, blue: 0.32)

    private var years: [Int] {
        let first = snapshot.years.first ?? state.displayedMonth.year
        let last = snapshot.years.last ?? state.displayedMonth.year
        return Array(first...last)
    }
    private var month: YearMonth { state.displayedMonth }
    private var days: [Day] {
        guard let first = clock.date(Day(month.year, month.month, 1)),
              let range = clock.calendar.range(of: .day, in: .month, for: first) else { return [] }
        return range.map { Day(month.year, month.month, $0) }
    }
    private var leadingDays: Int {
        guard let first = days.first, let date = clock.date(first) else { return 0 }
        return clock.calendar.component(.weekday, from: date) - 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("时间轮").font(.headline)
                Spacer()
                Text("Mac 当前时区").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    wheel
                    HStack(spacing: 4) {
                        Button { shiftYear(-1) } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("时间轮上一年")
                            .disabled(month.year <= years.first!)
                        Picker("浏览年份", selection: Binding(
                            get: { month.year },
                            set: { state.browse(YearMonth($0, month.month)) })) {
                                ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                            }
                            .labelsHidden().frame(width: 90)
                            .accessibilityLabel("时间轮浏览年份")
                        Button { shiftYear(1) } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel("时间轮下一年")
                            .disabled(month.year >= years.last!)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("日历上个月")
                            .disabled(month.month == 1 && month.year <= years.first!)
                        Spacer()
                        Text("\(String(month.year)) 年 \(month.month) 月").font(.subheadline.bold())
                            .accessibilityLabel("日历当前月份 \(String(month.year)) 年 \(month.month) 月")
                        Spacer()
                        Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel("日历下个月")
                            .disabled(month.month == 12 && month.year >= years.last!)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                        ForEach(Array(["日", "一", "二", "三", "四", "五", "六"].enumerated()), id: \.offset) {
                            Text($0.element).font(.caption2).foregroundStyle(.secondary)
                        }
                        ForEach(0..<leadingDays, id: \.self) { _ in Color.clear.frame(height: 24) }
                        ForEach(days, id: \.self) { day in
                            Button { state.selectDay(day) } label: {
                                VStack(spacing: 1) {
                                    Text("\(day.day)").font(.caption)
                                    Circle().fill(snapshot.datedCounts[day] == nil ? Color.clear : accent)
                                        .frame(width: 3, height: 3)
                                }
                                .frame(maxWidth: .infinity).frame(height: 24)
                                .background(isSelected(day) ? accent.opacity(0.16) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                                .overlay {
                                    if isEdge(day) { RoundedRectangle(cornerRadius: 5).stroke(accent, lineWidth: 1.5) }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("日历日期 \(day.label)，\(snapshot.datedCounts[day] ?? 0) 条拍摄记录")
                            .accessibilityValue(isSelected(day) ? "已选择" : "未选择")
                        }
                    }
                    Text(state.rangeError ?? rangeLabel).font(.caption)
                        .foregroundStyle(state.rangeError == nil ? accent : .red)
                        .frame(minHeight: 24, alignment: .topLeading)
                        .accessibilityLabel("日期范围状态")
                        .accessibilityValue(state.rangeError ?? rangeLabel)
                    HStack {
                        Button("选择整月") { state.selectWholeMonth(clock: clock) }
                            .accessibilityLabel("选择日历整月")
                        Button("清除时间") { state.clearTime() }
                            .accessibilityLabel("清除时间选择")
                    }.font(.caption)
                    Text("圆点表示有记录。先选起始日，再选结束日，可跨月。")
                        .font(.caption2).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
            }
        }.padding(12)
    }

    private var wheel: some View {
        ZStack {
            ForEach(1...12, id: \.self) { index in
                let angle = Double(index - 1) * 30 - 75
                Button { state.browse(YearMonth(month.year, index)) } label: {
                    ZStack {
                        MonthSector(month: index).fill(index == month.month ? accent : accent.opacity(0.08))
                        Text("\(index)月").font(.caption2)
                            .foregroundStyle(index == month.month ? .white : .primary)
                            .position(x: 100 + 78 * cos(angle * .pi / 180),
                                      y: 100 + 78 * sin(angle * .pi / 180))
                    }.frame(width: 200, height: 200)
                }
                .buttonStyle(.plain)
                .contentShape(MonthSector(month: index))
                .accessibilityLabel("时间轮月份 \(String(month.year)) 年 \(index) 月")
                .accessibilityValue(index == month.month ? "当前浏览月份，不代表日期筛选" : "浏览月份")
            }
            VStack(spacing: 3) {
                Text("\(month.month) 月").font(.title2.weight(.semibold))
                Text("\(monthCount) 条记录").font(.caption2).foregroundStyle(.secondary)
            }.allowsHitTesting(false).accessibilityElement(children: .combine)
        }.frame(width: 200, height: 200)
    }
    private var monthCount: Int {
        snapshot.datedCounts.reduce(0) { $0 + ($1.key.year == month.year && $1.key.month == month.month ? $1.value : 0) }
    }
    private var rangeLabel: String {
        switch state.timeSelection {
        case .all: "点击起始日，再点击结束日"
        case .unknown: "日期未知，不参与日期范围"
        case let .range(start, end):
            state.rangeDraftStart == nil ? "\(start.label) 至 \(end.label)（含起止日）" : "\(start.label) → 请选择结束日"
        }
    }
    private func isSelected(_ day: Day) -> Bool {
        if case let .range(start, end) = state.timeSelection { return day >= start && day <= end }
        return false
    }
    private func isEdge(_ day: Day) -> Bool {
        if case let .range(start, end) = state.timeSelection { return day == start || day == end }
        return false
    }
    private func shiftYear(_ delta: Int) { state.browse(YearMonth(month.year + delta, month.month)) }
    private func shiftMonth(_ delta: Int) { state.browse(month.shifted(by: delta)) }
}

private struct MonthSector: Shape {
    let month: Int
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let start = Angle.degrees(Double(month - 1) * 30 - 89)
        let end = Angle.degrees(Double(month) * 30 - 91)
        var path = Path()
        path.addArc(center: center, radius: 98, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: 59, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

extension Day {
    var label: String { String(format: "%04d.%02d.%02d", year, month, day) }
}
