import Foundation
import Testing
@testable import PhotoFootprintsCore

struct PublicCityDataTests {
    @Test func approvedPublicAdministrativeCityExamples() async throws {
        guard let path = ProcessInfo.processInfo.environment["CITY_DATA_TEST_PATH"] else { return }
        let store = try CityBoundaryStore(url: URL(fileURLWithPath: path))
        let samples: [(String, Double, Double, String, String)] = [
            ("Guangzhou", 113.2644, 23.1291, "CN", "wd:Q16572"),
            ("Huadu", 113.2200, 23.4040, "CN", "wd:Q16572"),
            ("Bangkok", 100.5018, 13.7563, "TH", "wd:Q1861"),
            ("Don Mueang", 100.6019, 13.9133, "TH", "wd:Q1861"),
            ("Mitaka", 139.5590, 35.6840, "JP", "wd:Q1490"),
            ("Hachioji", 139.3380, 35.6550, "JP", "wd:Q1490")]
        for (label, x, y, country, entity) in samples {
            let city = try await store.city(at: Coordinate(latitude: y, longitude: x))
            #expect(city.countryCode == country, "\(label)")
            #expect(city.entityID == entity, "\(label)")
        }
        do {
            _ = try await store.city(at: Coordinate(latitude: 0, longitude: -140))
            Issue.record("Open ocean must remain unresolved")
        } catch { #expect(error as? CityQueryFailure == .unresolved) }
        print("Public administrative examples: \(samples.count); ocean gap: 1")
    }
}
