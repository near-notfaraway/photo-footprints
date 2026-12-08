import Foundation
import SQLite3
import Testing
@testable import PhotoFootprintsCore

struct CityBoundaryTests {
    @Test func polygonsHolesEdgesMultipolygonsAndBothEndianOrders() async throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try CityBoundaryStore(url: url)
        #expect(try await store.city(at: point(1, 1)).entityID == "wd:Q1")
        await expectUnresolved(store, point(3, 3))
        #expect(try await store.city(at: point(2, 3)).entityID == "wd:Q1")
        #expect(try await store.city(at: point(0, 1)).entityID == "wd:Q1")
        #expect(try await store.city(at: point(11, 1)).entityID == "gers:two")
        #expect(try await store.city(at: point(15, 1)).entityID == "gers:two")
        await expectUnresolved(store, point(50, 50))
    }

    @Test func primaryUniqueWinsAndPrimaryAmbiguityNeverUsesSupplement() async throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try CityBoundaryStore(url: url)
        #expect(try await store.city(at: point(1, 1)).entityID == "wd:Q1")
        await expectUnresolved(store, point(5.5, 1))
        #expect(try await store.city(at: point(21, 1)).entityID == "wd:Q3")
    }

    @Test func catalogAndReadOnlyFailureAreExplicit() async throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let before = try Data(contentsOf: url)
        let store = try CityBoundaryStore(url: url)
        #expect(try await store.catalog().version == CityDataVersion(format: 1, rule: "outermost-city-v1", digest: "fixture"))
        #expect(try await store.catalog().cities.count == 3)
        _ = try await store.city(at: point(1, 1))
        #expect(try Data(contentsOf: url) == before)
        let missing = url.appendingPathExtension("missing")
        #expect(throws: CityQueryFailure.unavailable) { _ = try CityBoundaryStore(url: missing) }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    private func expectUnresolved(_ store: CityBoundaryStore, _ point: Coordinate) async {
        do {
            _ = try await store.city(at: point)
            Issue.record("Expected no unique city")
        } catch { #expect(error as? CityQueryFailure == .unresolved) }
    }
    private func point(_ x: Double, _ y: Double) -> Coordinate { Coordinate(latitude: y, longitude: x) }
    private func fixture() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("boundary-\(UUID().uuidString).sqlite")
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(db) }
        let schema = """
        CREATE TABLE metadata(key TEXT PRIMARY KEY,value TEXT NOT NULL);
        INSERT INTO metadata VALUES('format','1'),('rule','outermost-city-v1'),('digest','fixture');
        CREATE TABLE city(country TEXT,entity TEXT,region TEXT,name TEXT,PRIMARY KEY(country,entity));
        INSERT INTO city VALUES('AA','wd:Q1','Region','One'),('AA','gers:two',NULL,'Two'),('AA','wd:Q3',NULL,'Three');
        CREATE TABLE area(rowid INTEGER PRIMARY KEY,wkb BLOB,layer INTEGER);
        CREATE TABLE city_area(area_rowid INTEGER,country TEXT,entity TEXT);
        CREATE VIRTUAL TABLE bounds USING rtree(rowid,xmin,xmax,ymin,ymax);
        """
        #expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
        let geometries: [(Data, Double, Double, String, Int)] = [
            (polygon([ring(0, 0, 6, 6), ring(2, 2, 4, 4)]), 0, 6, "wd:Q1", 0),
            (multi([polygon([ring(10, 0, 12, 2)], little: false), polygon([ring(14, 0, 16, 2)])]), 10, 16, "gers:two", 0),
            (polygon([ring(5, 0, 7, 2)]), 5, 7, "gers:two", 0),
            (polygon([ring(0, 0, 22, 6), ring(2, 2, 4, 4)]), 0, 22, "wd:Q3", 1)]
        for (index, item) in geometries.enumerated() {
            let id = index + 1
            let hex = item.0.map { String(format: "%02x", $0) }.joined()
            let sql = """
            INSERT INTO area VALUES(\(id),X'\(hex)',\(item.4));
            INSERT INTO city_area VALUES(\(id),'AA','\(item.3)');
            INSERT INTO bounds VALUES(\(id),\(item.1),\(item.2),0,6);
            """
            #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        return url
    }
    private func ring(_ x: Double, _ y: Double, _ maxX: Double, _ maxY: Double) -> [(Double, Double)] {
        [(x,y),(maxX,y),(maxX,maxY),(x,maxY),(x,y)]
    }
    private func polygon(_ rings: [[(Double, Double)]], little: Bool = true) -> Data {
        var data = Data([little ? 1 : 0])
        data.append(integer(3, little))
        data.append(integer(UInt32(rings.count), little))
        for ring in rings {
            data.append(integer(UInt32(ring.count), little))
            for (x, y) in ring {
                for value in [x, y] {
                    var bits = little ? value.bitPattern.littleEndian : value.bitPattern.bigEndian
                    data.append(withUnsafeBytes(of: &bits) { Data($0) })
                }
            }
        }
        return data
    }
    private func multi(_ polygons: [Data]) -> Data {
        var data = Data([1])
        data.append(integer(6, true))
        data.append(integer(UInt32(polygons.count), true))
        for polygon in polygons { data.append(polygon) }
        return data
    }
    private func integer(_ value: UInt32, _ little: Bool) -> Data {
        var bits = little ? value.littleEndian : value.bigEndian
        return withUnsafeBytes(of: &bits) { Data($0) }
    }
}
