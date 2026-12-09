#!/usr/bin/env python3
"""Build a read-only city resource from fixed local public inputs, never photo data."""
import argparse
from collections import defaultdict
import hashlib
import json
import math
from pathlib import Path
import re
import sqlite3


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def identity(country, wikidata, division):
    return country, "wd:" + wikidata if wikidata else "gers:" + division


def parquet_digest(path):
    """Hash logical rows, not Parquet compression, writer metadata or row order."""
    import duckdb
    db = duckdb.connect(config={"threads": "1", "memory_limit": "1GB", "preserve_insertion_order": "false"})
    digest = hashlib.sha256()
    def encode(value):
        if isinstance(value, bytes):
            return {"wkb_hex": value.hex()}
        raise TypeError(type(value).__name__)
    row_hashes = []
    cursor = db.execute("SELECT * FROM read_parquet(?)", [str(path)])
    while rows := cursor.fetchmany(64):
        for row in rows:
            record = json.dumps(row, sort_keys=True, separators=(",", ":"), default=encode).encode()
            row_hashes.append(hashlib.sha256(record).digest())
    for row_hash in sorted(row_hashes):
        digest.update(row_hash)
    db.close()
    return digest.hexdigest()


def highest(hierarchies, candidates):
    roots = {next((item["division_id"] for item in chain
                   if item["division_id"] in candidates), None) for chain in hierarchies or []}
    return next(iter(roots)) if len(roots) == 1 else None


def reconstruct(root, manifest, prototype):
    """Rebuild selected geometry from Parquet and primary GeoJSON, retaining all precision."""
    import duckdb
    from shapely.geometry import shape

    db = duckdb.connect(config={"threads": "2", "memory_limit": "1GB"})
    def read(name, columns):
        return db.execute(f"SELECT {columns} FROM read_parquet(?)", [str(root / name)]).fetchall()
    cities = read("overture-global-cities.parquet", "id,country,region,names,wikidata,hierarchies")
    chains = {row[0]: row[5] for row in cities}
    chains.update(read("overture-global-parents.parquet", "id,hierarchies"))
    covered = read("overture-global-covered.parquet", "city_id,area_id,boundary_id")
    links = defaultdict(set)
    for city, _, boundary in covered:
        links[city].add(boundary)
    territories = {city: highest(hierarchy, links[city])
                   for city, _, _, _, _, hierarchy in cities}
    named = {value for value in territories.values() if value}
    roots = {highest(chains[boundary], named) for boundary in named}
    roots.discard(None)
    selected = {row for row in covered if row[2] in roots}
    expected = set(prototype.execute("SELECT city,area,boundary FROM city_area")) if prototype else selected
    if selected != expected:
        raise ValueError(f"Hierarchy reconstruction differs from approved source: {len(selected ^ expected)} links")
    city_rows = []
    for division, country, region, names, wikidata, hierarchy in cities:
        common = names.get("common") or {}
        name = common.get("zh-Hans") or common.get("zh") or names.get("primary") or common.get("en")
        city_rows.append((division, country, region, name, wikidata))
    by_entity = {}
    for division, country, _, _, wikidata in sorted(city_rows):
        by_entity.setdefault(identity(country, wikidata, division), division)
    geometries = {}
    for area, division, country, bbox, wkb, sources in read(
            "overture-global-geometry.parquet", "id,division_id,country,bbox,geometry,sources"):
        if division in roots:
            geometries[area] = (division, country, bytes(wkb), json.dumps(sources, separators=(",", ":")),
                                (bbox["xmin"], bbox["xmax"], bbox["ymin"], bbox["ymax"]))
    for row in manifest["fallback_source_rows"]:
        raw = root / "wof-primary-system-cert-candidates" / f"{row['id']}.geojson"
        if sha256(raw) != row["sha256"]:
            raise ValueError(f"Changed WOF raw input {row['id']}")
        feature = json.loads(raw.read_bytes())
        props = feature["properties"]
        if (props["wof:country"] != row["country"]
                or "wd:" + props["wof:concordances"]["wd:id"] != row["entity"]
                or props.get("mz:is_current") != row["current"]
                or props.get("src:geom") != row["geom_source"]
                or props.get("mz:is_current") == 0
                or any(re.search(r"\d", str(props.get(field) or "")) for field in ("edtf:cessation", "edtf:deprecated"))
                or props.get("mz:is_funky") == 1 or props.get("mz:is_approximate") == 1
                or props.get("wof:superseded_by")):
            raise ValueError(f"Changed WOF identity/status {row['id']}")
        geometry = shape(feature["geometry"])
        if geometry.geom_type not in ("Polygon", "MultiPolygon") or geometry.is_empty or not geometry.is_valid:
            raise ValueError(f"Invalid WOF primary geometry {row['id']}")
        x1, y1, x2, y2 = geometry.bounds
        area = "wof:" + str(row["id"])
        division = by_entity[(row["country"], row["entity"])]
        sources = json.dumps({"url": row["url"], "raw_sha256": row["sha256"]})
        geometries[area] = (division, row["country"], geometry.wkb, sources, (x1, x2, y1, y2))
    db.close()
    if prototype:
        expected_rows = list(prototype.execute("SELECT id,country,region,name,wikidata FROM city ORDER BY id"))
        if sorted(city_rows) != expected_rows:
            raise ValueError("Reconstructed city display or identity differs")
        if set(geometries) != {row[0] for row in prototype.execute("SELECT id FROM area")}:
            raise ValueError("Reconstructed geometry inventory differs")
        for area, (division, country, wkb, sources, _) in geometries.items():
            old = prototype.execute("SELECT division,country,wkb,sources FROM area WHERE id=?", (area,)).fetchone()
            if (division, country, wkb, sources) != old:
                raise ValueError(f"Geometry/identity/source precision differs {area}")
        print("Raw reconstruction equivalent to fixed prototype", flush=True)
    print("Reconstructed:", len(city_rows), "cities,", len(selected), "links,",
          len(geometries), "geometries; all hierarchy chains checked", flush=True)
    return sorted(city_rows), selected, geometries


def add_city_points(db):
    from shapely import wkb

    db.execute("""CREATE TABLE city_point(country TEXT,entity TEXT,latitude REAL NOT NULL,
                 longitude REAL NOT NULL,PRIMARY KEY(country,entity),
                 FOREIGN KEY(country,entity) REFERENCES city(country,entity))""")
    best = {}
    for area, encoded, layer, country, entity in db.execute("""
        SELECT area.id,area.wkb,area.layer,city_area.country,city_area.entity
        FROM city_area JOIN area ON area.rowid=city_area.area_rowid
        JOIN city ON city.country=city_area.country AND city.entity=city_area.entity
    """):
        geometry = wkb.loads(encoded)
        if geometry.geom_type not in ("Polygon", "MultiPolygon"):
            raise ValueError(f"Unexpected representative geometry: {area}")
        members = geometry.geoms if geometry.geom_type == "MultiPolygon" else (geometry,)
        for index, member in enumerate(members):
            size = member.area
            if not math.isfinite(size) or size <= 0:
                continue
            identity = (country, entity)
            rank = (layer, -size, area, index)
            if identity in best and best[identity][0] <= rank:
                continue
            point = member.representative_point()
            if point.is_empty or not member.contains(point) or not (-90 <= point.y <= 90 and -180 <= point.x <= 180):
                raise ValueError(f"Invalid representative point: {area}")
            best[identity] = (rank, point.y, point.x)
    expected = set(db.execute("SELECT DISTINCT country,entity FROM city_area"))
    if best.keys() != expected:
        raise ValueError("Representative points do not cover every boundary city")
    rows = [(*identity, latitude, longitude) for identity, (_, latitude, longitude) in sorted(best.items())]
    db.executemany("INSERT INTO city_point VALUES(?,?,?,?)", rows)
    return hashlib.sha256(json.dumps(rows, separators=(",", ":"), allow_nan=False).encode()).hexdigest()


def build(root, destination, manifest_path, rebuild):
    manifest = json.loads(manifest_path.read_bytes())
    prototype_path = root / manifest["prototype"]["filename"]
    if prototype_path.exists() and sha256(prototype_path) != manifest["prototype"]["sha256"]:
        raise ValueError("Prototype digest mismatch")
    for row in manifest["inputs"]:
        path = root / row["filename"]
        valid = (parquet_digest(path) == row["logical_sha256"] if "logical_sha256" in row
                 else sha256(path) == row["sha256"])
        if not valid:
            raise ValueError(f"Input digest mismatch: {path.name}")
    prototype = sqlite3.connect(f"file:{prototype_path}?mode=ro", uri=True) if prototype_path.exists() else None
    if rebuild:
        city_rows, selected, geometries = reconstruct(root, manifest, prototype)
    else:
        if not prototype:
            raise ValueError("Without the optional prototype, use --rebuild")
        city_rows = list(prototype.execute("SELECT id,country,region,name,wikidata FROM city ORDER BY id"))
        selected = list(prototype.execute("SELECT city,area,boundary FROM city_area"))
        geometries = {}
        for rowid, area, division, country, wkb, sources in prototype.execute(
                "SELECT rowid,id,division,country,wkb,sources FROM area"):
            bbox = prototype.execute("SELECT xmin,xmax,ymin,ymax FROM bounds WHERE rowid=?", (rowid,)).fetchone()
            geometries[area] = (division, country, wkb, sources, bbox)
    if destination.exists():
        raise ValueError("Choose an unused output; never overwrite an existing resource")
    destination.parent.mkdir(parents=True, exist_ok=True)
    output = sqlite3.connect(destination)
    output.executescript("""
        CREATE TABLE metadata(key TEXT PRIMARY KEY,value TEXT NOT NULL);
        CREATE TABLE city(country TEXT,entity TEXT,region TEXT,name TEXT,PRIMARY KEY(country,entity));
        CREATE TABLE area(rowid INTEGER PRIMARY KEY,id TEXT UNIQUE,division TEXT,country TEXT,wkb BLOB,sources TEXT,layer INTEGER);
        CREATE TABLE city_area(area_rowid INTEGER,country TEXT,entity TEXT,PRIMARY KEY(area_rowid,country,entity));
        CREATE INDEX city_area_area ON city_area(area_rowid);
        CREATE VIRTUAL TABLE bounds USING rtree(rowid,xmin,xmax,ymin,ymax);
    """)
    keys = {}
    entities = {}
    for division, country, region, name, wikidata in city_rows:
        key = identity(country, wikidata, division)
        keys[division] = key
        entities.setdefault(key, (region, name))
    output.executemany("INSERT INTO city VALUES(?,?,?,?)",
                       [(*key, *value) for key, value in sorted(entities.items())])
    primary = defaultdict(set)
    for city, area, _ in selected:
        primary[area].add(keys[city])
    fallback = {"wof:" + str(row["id"]): (row["country"], row["entity"])
                for row in manifest["fallback_source_rows"]}
    digest = hashlib.sha256()
    for rowid, (area, values) in enumerate(sorted(geometries.items()), start=1):
        division, country, wkb, sources, bbox = values
        layer = int(area in fallback)
        memberships = {fallback[area]} if layer else primary[area]
        if not memberships:
            raise ValueError(f"Boundary has no city identity: {area}")
        output.execute("INSERT INTO area VALUES(?,?,?,?,?,?,?)", (rowid, area, division, country, wkb, sources, layer))
        output.execute("INSERT INTO bounds VALUES(?,?,?,?,?)", (rowid, *bbox))
        output.executemany("INSERT INTO city_area VALUES(?,?,?)", [(rowid, *key) for key in sorted(memberships)])
        record = json.dumps([area, division, country, sources, layer, sorted(memberships)], separators=(",", ":")).encode()
        digest.update(len(record).to_bytes(8, "big"))
        digest.update(record)
        digest.update(len(wkb).to_bytes(8, "big"))
        digest.update(wkb)
    digest.update(json.dumps(sorted((key, value) for key, value in entities.items()), separators=(",", ":")).encode())
    metadata = {"format": "1", "rule": manifest["rule"], "digest": digest.hexdigest(),
                "city_point_rule": "point-on-surface-v1", "city_point_digest": add_city_points(output),
                "overture_release": manifest["overture_release"],
                "wof_revisions": json.dumps(sorted({row["url"].split("/")[5] for row in manifest["fallback_source_rows"]})),
                "source_manifest_sha256": sha256(manifest_path),
                "prototype_sha256": manifest["prototype"]["sha256"]}
    output.executemany("INSERT INTO metadata VALUES(?,?)", sorted(metadata.items()))
    output.commit()
    assert output.execute("PRAGMA quick_check").fetchone() == ("ok",)
    print("Formal resource:", destination, "bytes:", destination.stat().st_size,
          "city:", len(entities), "area:", output.execute("SELECT count(*) FROM area").fetchone()[0],
          "fallback:", len(fallback), "content digest:", digest.hexdigest(), flush=True)
    output.close()
    if prototype:
        prototype.close()
    print("SQLite SHA256:", sha256(destination))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, default=Path(__file__).resolve().parents[1] / "Resources/city-sources.json")
    parser.add_argument("--rebuild", action="store_true", help="Reconstruct Parquet/GeoJSON; compare prototype if present")
    args = parser.parse_args()
    build(args.source_dir, args.output, args.manifest, args.rebuild)
