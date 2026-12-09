import Foundation
import Observation

public struct ManualCityID: Codable, Hashable, Sendable {
    public let countryCode: String
    public let entityID: String

    public init(_ city: CityID) {
        countryCode = city.countryCode
        entityID = city.entityID
    }

    fileprivate var isValid: Bool {
        !countryCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !entityID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct CityChoice: Identifiable, Sendable {
    public let city: CityID
    public let coordinate: Coordinate
    public var id: ManualCityID { ManualCityID(city) }
    public var countryName: String {
        Locale(identifier: "zh_CN").localizedString(forRegionCode: city.countryCode) ?? city.countryCode
    }
    public var label: String {
        [city.locality, city.administrativeArea, countryName].compactMap { $0 }.joined(separator: " · ")
    }

    public static func search(in choices: [Self], term: String) -> [Self] {
        let tokens = term.split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return [] }
        return choices.filter { choice in
            let text = "\(choice.label) \(choice.city.countryCode) \(choice.city.entityID)"
            return tokens.allSatisfy { text.localizedStandardContains($0) }
        }.sorted { $0.city.sortKey < $1.city.sortKey }
    }
}

public struct ManualTag: Codable, Equatable, Sendable {
    public let day: Day?
    public let city: ManualCityID?
    public var isEmpty: Bool { day == nil && city == nil }

    public init(day: Day?, city: ManualCityID?) { self.day = day; self.city = city }
}

public enum TagEdit<Value: Equatable>: Equatable {
    case keep, set(Value), clear

    fileprivate func applying(to current: Value?) -> Value? {
        switch self {
        case .keep: current
        case .set(let value): value
        case .clear: nil
        }
    }
}

public enum ManualTagError: LocalizedError, Equatable {
    case unreadable, originalAvailable, invalidDay, cityUnavailable, assetUnavailable, writeFailed
    public var errorDescription: String? {
        switch self {
        case .unreadable: "本机补标文件无法读取，已保留原文件。"
        case .originalAvailable: "照片已取得原始日期或识别城市。请保留该字段，或清除已有补标。"
        case .invalidDay: "请选择有效的拍摄日期。"
        case .cityUnavailable: "该城市不在当前离线目录里，请重新选择。"
        case .assetUnavailable: "照片库尚未就绪，或当前照片已不可访问。请刷新后再试。"
        case .writeFailed: "无法保存本机补标。草稿仍保留，可重试。"
        }
    }
}

@Observable @MainActor
public final class ManualTagStore {
    private struct Document: Codable {
        var version: Int
        var entries: [String: ManualTag]
    }
    public static var defaultURL: URL {
        CityCache.defaultURL.deletingLastPathComponent().appendingPathComponent("manual-tags-v1.json")
    }
    public private(set) var entries: [String: ManualTag] = [:]
    public private(set) var readError: ManualTagError?
    private let url: URL

    public init(url: URL = ManualTagStore.defaultURL) {
        self.url = url
        do {
            let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
            guard document.version == 1, document.entries.allSatisfy({ id, tag in
                !id.isEmpty && tag.day?.isValid != false && tag.city?.isValid != false
            }) else { throw ManualTagError.unreadable }
            entries = document.entries.filter { !$0.value.isEmpty }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // First run has no file.
        } catch {
            readError = .unreadable
        }
    }

    public func save(asset: AssetMetadata, recognizedCity: CityID?, directory: [ManualCityID: CityChoice],
                     day: TagEdit<Day>, city: TagEdit<ManualCityID>) throws {
        if let readError { throw readError }
        if case .set(let value) = day {
            guard asset.capturedAt == nil else { throw ManualTagError.originalAvailable }
            guard value.isValid else { throw ManualTagError.invalidDay }
        }
        if case .set(let value) = city {
            guard recognizedCity == nil else { throw ManualTagError.originalAvailable }
            guard directory[value] != nil else { throw ManualTagError.cityUnavailable }
        }
        let current = entries[asset.id]
        let tag = ManualTag(day: day.applying(to: current?.day), city: city.applying(to: current?.city))
        var next = entries
        next[asset.id] = tag.isEmpty ? nil : tag
        guard next != entries else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(Document(version: 1, entries: next))
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch { throw ManualTagError.writeFailed }
        entries = next
    }
}
