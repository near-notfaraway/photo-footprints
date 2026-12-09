import CoreLocation
import Foundation
import SQLite3

public actor CityBoundaryStore {
    private let connection: BoundaryConnection
    private let data: CityCatalog
    private let cities: [CityID: CityID]
    private let pointRule: String?
    private var directory: [ManualCityID: CityChoice]?

    public init(url: URL) throws {
        let connection = try BoundaryConnection(url: url)
        let metadata = try connection.prepare("SELECT key,value FROM metadata")
        defer { sqlite3_finalize(metadata) }
        var values: [String: String] = [:]
        while try connection.next(metadata) {
            values[connection.text(metadata, 0)] = connection.text(metadata, 1)
        }
        guard values["format"] == "1", values["rule"] == "outermost-city-v1",
              let digest = values["digest"], !digest.isEmpty else { throw CityQueryFailure.unavailable }
        let statement = try connection.prepare("SELECT country,entity,region,name FROM city ORDER BY country,entity")
        defer { sqlite3_finalize(statement) }
        var cities: [CityID: CityID] = [:]
        while try connection.next(statement) {
            guard let city = CityID(countryCode: connection.text(statement, 0),
                                    entityID: connection.text(statement, 1),
                                    administrativeArea: sqlite3_column_type(statement, 2) == SQLITE_NULL
                                        ? nil : connection.text(statement, 2),
                                    locality: connection.text(statement, 3)) else { throw CityQueryFailure.unavailable }
            cities[city] = city
        }
        // Preparing the spatial join also checks the resource schema before cache reuse.
        let spatial = try connection.prepare(Self.spatialSQL)
        sqlite3_finalize(spatial)
        self.connection = connection
        self.cities = cities
        pointRule = values["city_point_rule"]
        self.data = CityCatalog(version: CityDataVersion(format: 1, rule: values["rule"]!, digest: digest),
                                cities: Array(cities.values))
    }
    public func catalog() throws -> CityCatalog {
        try Task.checkCancellation()
        return data
    }
    public func manualDirectory() throws -> [ManualCityID: CityChoice] {
        try Task.checkCancellation()
        if let directory { return directory }
        guard pointRule == "point-on-surface-v1" else { throw CityQueryFailure.unavailable }
        let statement = try connection.prepare("""
            SELECT ca.country,ca.entity,p.latitude,p.longitude
            FROM (SELECT DISTINCT country,entity FROM city_area) ca
            LEFT JOIN city_point p ON ca.country=p.country AND ca.entity=p.entity
            """)
        defer { sqlite3_finalize(statement) }
        var choices: [ManualCityID: CityChoice] = [:]
        while try connection.next(statement) {
            try Task.checkCancellation()
            let lat = sqlite3_column_double(statement, 2)
            let lon = sqlite3_column_double(statement, 3)
            guard (2...3).allSatisfy({ [SQLITE_FLOAT, SQLITE_INTEGER].contains(sqlite3_column_type(statement, Int32($0))) }),
                  CLLocationCoordinate2DIsValid(.init(latitude: lat, longitude: lon)),
                  let key = CityID(countryCode: connection.text(statement, 0),
                                   entityID: connection.text(statement, 1), administrativeArea: nil, locality: "lookup"),
                  let city = cities[key] else { throw CityQueryFailure.unavailable }
            let choice = CityChoice(city: city, coordinate: Coordinate(latitude: lat, longitude: lon))
            guard choices.updateValue(choice, forKey: choice.id) == nil else { throw CityQueryFailure.unavailable }
        }
        guard !choices.isEmpty else { throw CityQueryFailure.unavailable }
        directory = choices
        return choices
    }
    private static let spatialSQL = """
        SELECT area.wkb,city_area.country,city_area.entity FROM bounds
        JOIN area USING(rowid) JOIN city_area ON city_area.area_rowid=area.rowid
        WHERE xmin<=?1 AND xmax>=?1 AND ymin<=?2 AND ymax>=?2 AND area.layer=?3
        """
    public func city(at coordinate: Coordinate) throws -> CityID {
        try Task.checkCancellation()
        guard CLLocationCoordinate2DIsValid(.init(latitude: coordinate.latitude, longitude: coordinate.longitude))
        else { throw CityQueryFailure.unresolved }
        let statement = try connection.prepare(Self.spatialSQL)
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, coordinate.longitude)
        sqlite3_bind_double(statement, 2, coordinate.latitude)
        for layer in 0...1 {
            sqlite3_bind_int(statement, 3, Int32(layer))
            var hits = Set<CityID>()
            while try connection.next(statement) {
                try Task.checkCancellation()
                guard let blob = sqlite3_column_blob(statement, 0) else { throw CityQueryFailure.unavailable }
                let bytes = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 0)))
                if try BoundaryWKB.covers(bytes, coordinate) {
                    guard let key = CityID(countryCode: connection.text(statement, 1),
                                           entityID: connection.text(statement, 2),
                                           administrativeArea: nil, locality: "lookup"),
                          let city = cities[key] else { throw CityQueryFailure.unavailable }
                    hits.insert(city)
                    if hits.count > 1 { throw CityQueryFailure.unresolved }
                }
            }
            if let city = hits.first { return city }
            sqlite3_reset(statement)
        }
        throw CityQueryFailure.unresolved
    }
}

// The actor is the sole caller; this owner closes its non-Sendable C handle at teardown.
private final class BoundaryConnection: @unchecked Sendable {
    private var db: OpaquePointer?
    init(url: URL) throws {
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            db = nil
            throw CityQueryFailure.unavailable
        }
    }
    deinit { sqlite3_close(db) }
    func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CityQueryFailure.unavailable
        }
        return statement
    }
    func next(_ statement: OpaquePointer) throws -> Bool {
        let code = sqlite3_step(statement)
        guard code == SQLITE_ROW || code == SQLITE_DONE else { throw CityQueryFailure.unavailable }
        return code == SQLITE_ROW
    }
    func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        guard let text = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: text)
    }
}

enum BoundaryWKB {
    static func covers(_ data: Data, _ point: Coordinate) throws -> Bool {
        try data.withUnsafeBytes { bytes in
            var reader = Reader(bytes: bytes)
            let result = try reader.geometry(point)
            guard reader.offset == bytes.count else { throw CityQueryFailure.unavailable }
            return result
        }
    }
    private struct Reader {
        let bytes: UnsafeRawBufferPointer
        var offset = 0
        mutating func integer<T: FixedWidthInteger>(_ type: T.Type, little: Bool) throws -> T {
            guard bytes.count - offset >= MemoryLayout<T>.size else { throw CityQueryFailure.unavailable }
            let raw = bytes.loadUnaligned(fromByteOffset: offset, as: T.self)
            offset += MemoryLayout<T>.size
            return little ? T(littleEndian: raw) : T(bigEndian: raw)
        }
        mutating func geometry(_ point: Coordinate, polygonOnly: Bool = false) throws -> Bool {
            let order = try integer(UInt8.self, little: true)
            guard order <= 1 else { throw CityQueryFailure.unavailable }
            let little = order == 1
            let type = try integer(UInt32.self, little: little)
            let count = Int(try integer(UInt32.self, little: little))
            guard count > 0, count <= bytes.count - offset else { throw CityQueryFailure.unavailable }
            if type == 3 { return try polygon(point, rings: count, little: little) }
            guard type == 6, !polygonOnly else { throw CityQueryFailure.unavailable }
            var contained = false
            for _ in 0..<count {
                try Task.checkCancellation()
                let hit = try geometry(point, polygonOnly: true)
                contained = contained || hit
            }
            return contained
        }
        mutating func polygon(_ point: Coordinate, rings: Int, little: Bool) throws -> Bool {
            var exterior = false
            var hole = false
            var boundary = false
            for index in 0..<rings {
                try Task.checkCancellation()
                let count = Int(try integer(UInt32.self, little: little))
                guard count >= 4, count <= (bytes.count - offset) / 16 else { throw CityQueryFailure.unavailable }
                var first: (Double, Double)?
                var previous: (Double, Double)?
                var inside = false
                for vertex in 0..<count {
                    if vertex % 1024 == 0 { try Task.checkCancellation() }
                    let x = Double(bitPattern: try integer(UInt64.self, little: little))
                    let y = Double(bitPattern: try integer(UInt64.self, little: little))
                    guard x.isFinite, y.isFinite else { throw CityQueryFailure.unavailable }
                    if let (ax, ay) = previous {
                        let px = point.longitude, py = point.latitude
                        let cross = (px - ax) * (y - ay) - (py - ay) * (x - ax)
                        let scale = abs((px - ax) * (y - ay)) + abs((py - ay) * (x - ax))
                        if abs(cross) <= scale * Double.ulpOfOne * 8,
                           px >= min(ax, x), px <= max(ax, x), py >= min(ay, y), py <= max(ay, y) {
                            boundary = true
                        }
                        if (ay > py) != (y > py), px < ax + (py - ay) * (x - ax) / (y - ay) {
                            inside.toggle()
                        }
                    } else { first = (x, y) }
                    previous = (x, y)
                }
                guard first?.0 == previous?.0, first?.1 == previous?.1 else { throw CityQueryFailure.unavailable }
                if index == 0 { exterior = inside } else { hole = hole || inside }
            }
            return boundary || (exterior && !hole)
        }
    }
}
